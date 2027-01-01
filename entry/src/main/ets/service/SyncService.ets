/**
 * Local HTTP server the PC client reaches through
 * `adb forward tcp:18877 tcp:18877` (HarmonyOS supports the same adb/hdc forwarding).
 *
 * Listens on 0.0.0.0:18877 with a raw TCP socket (no HTTP framework needed):
 * reads a POST /sync request, keeps the latest JSON snapshot in a singleton so
 * the page can render it.
 */
import socket from '@ohos.net.socket';
import { parseSyncPayload, SyncSnapshot } from '../model/Radar';

const PORT = 18877;
const MAX_HEADER_BYTES = 16 * 1024;
const MAX_BODY_BYTES = 1024 * 1024;
const MAX_REQUEST_BYTES = MAX_HEADER_BYTES + MAX_BODY_BYTES;
const MAX_ACTIVE_CONNECTIONS = 16;
const REQUEST_TIMEOUT_MS = 5000;

interface ParsedHeaders {
  contentLength: number;
}

/** Latest snapshot + connection state (read by the page on a timer). */
export class SyncState {
  latest: SyncSnapshot | null = null;
  lastSyncAt: number = 0;
  connected: boolean = false;
  error: string = '';

  clearSnapshot(): void {
    this.latest = null;
    this.lastSyncAt = 0;
    this.connected = false;
  }
}

export class SyncService {
  private static instance: SyncService | null = null;
  private server: socket.TCPSocketServer | null = null;
  private running: boolean = false;
  private connections: socket.TCPSocketConnection[] = [];
  readonly state: SyncState = new SyncState();

  static getInstance(): SyncService {
    if (SyncService.instance === null) {
      SyncService.instance = new SyncService();
    }
    return SyncService.instance;
  }

  isRunning(): boolean {
    return this.running;
  }

  start(): void {
    if (this.running) {
      return;
    }
    this.state.error = '';

    let server: socket.TCPSocketServer;
    try {
      server = socket.constructTCPSocketServerInstance();
      this.server = server;
      this.running = true;

      server.on('connect', (conn: socket.TCPSocketConnection) => {
        this.handleConnection(conn);
      });

      server.listen({ address: '0.0.0.0', port: PORT, family: 1 } as socket.NetAddress)
        .then(() => {
          if (this.server !== server || !this.running) {
            try {
              server.close();
            } catch (e) {
              // ignore a close race with stop()
            }
          }
        })
        .catch(() => {
          if (this.server !== server) {
            return;
          }
          this.server = null;
          this.running = false;
          this.state.clearSnapshot();
          this.state.connected = false;
          this.state.error = '无法监听同步端口';
          try {
            server.close();
          } catch (e) {
            // ignore
          }
        });
    } catch (e) {
      this.server = null;
      this.running = false;
      this.state.clearSnapshot();
      this.state.connected = false;
      this.state.error = '无法启动同步服务';
    }
  }

  stop(): void {
    this.running = false;

    const server = this.server;
    this.server = null;
    if (server !== null) {
      try {
        server.close();
      } catch (e) {
        // ignore
      }
    }

    const activeConnections = this.connections.slice();
    for (let i = 0; i < activeConnections.length; i++) {
      this.closeConnection(activeConnections[i]);
    }
    this.connections = [];
    this.state.clearSnapshot();
    this.state.error = '';
  }

  private handleConnection(conn: socket.TCPSocketConnection): void {
    if (this.connections.length >= MAX_ACTIVE_CONNECTIONS) {
      this.respond(conn, 503, '{"ok":false,"error":"too many connections"}');
      return;
    }
    this.connections.push(conn);

    let chunks: Uint8Array[] = [];
    let totalBytes = 0;
    let headerEnd = -1;
    let headerMatch = 0;
    let contentLength = -1;
    let expectedTotal = -1;
    let finished = false;
    let timeoutId = -1;

    const finish = (code: number, body: string): void => {
      if (finished) {
        return;
      }
      finished = true;
      if (timeoutId !== -1) {
        clearTimeout(timeoutId);
        timeoutId = -1;
      }
      this.respond(conn, code, body);
    };

    timeoutId = setTimeout(() => {
      finish(408, '{"ok":false,"error":"timeout"}');
    }, REQUEST_TIMEOUT_MS);

    conn.on('message', (info: socket.SocketMessageInfo) => {
      if (finished) {
        return;
      }

      const chunk = new Uint8Array(info.message);
      if (chunk.length === 0) {
        return;
      }
      if (totalBytes + chunk.length > MAX_REQUEST_BYTES) {
        finish(400, '{"ok":false,"error":"request too large"}');
        return;
      }

      chunks.push(chunk);
      for (let i = 0; i < chunk.length && headerEnd < 0; i++) {
        const byte = chunk[i];
        if ((headerMatch === 0 && byte === 0x0D)
            || (headerMatch === 2 && byte === 0x0D)) {
          headerMatch++;
        } else if ((headerMatch === 1 && byte === 0x0A)
                   || (headerMatch === 3 && byte === 0x0A)) {
          headerMatch++;
        } else {
          headerMatch = byte === 0x0D ? 1 : 0;
        }
        if (headerMatch === 4) {
          headerEnd = totalBytes + i + 1;
        }
      }
      totalBytes += chunk.length;

      if (headerEnd < 0) {
        if (totalBytes > MAX_HEADER_BYTES) {
          finish(400, '{"ok":false,"error":"headers too large"}');
        }
        return;
      }
      if (headerEnd > MAX_HEADER_BYTES) {
        finish(400, '{"ok":false,"error":"headers too large"}');
        return;
      }

      if (contentLength < 0) {
        const headerLength = headerEnd - 4;
        const headerBytes = SyncService.readRange(chunks, 0, headerLength);
        const headerText = SyncService.decodeAscii(headerBytes);
        const parsedHeaders = headerText === null ? null : SyncService.parseHeaders(headerText);
        if (parsedHeaders === null) {
          finish(400, '{"ok":false,"error":"bad request"}');
          return;
        }
        contentLength = parsedHeaders.contentLength;
        expectedTotal = headerEnd + contentLength;
      }

      if (totalBytes > expectedTotal) {
        finish(400, '{"ok":false,"error":"unexpected trailing data"}');
        return;
      }
      if (totalBytes < expectedTotal) {
        return;
      }

      const bodyBytes = SyncService.readRange(chunks, headerEnd, contentLength);
      const bodyText = SyncService.decodeUtf8Strict(bodyBytes);
      if (bodyText === null) {
        finish(400, '{"ok":false,"error":"invalid utf-8"}');
        return;
      }

      const payload = parseSyncPayload(bodyText);
      if (payload === null) {
        finish(400, '{"ok":false,"error":"invalid sync payload"}');
        return;
      }
      if (payload.snapshot !== null) {
        this.state.latest = payload.snapshot;
        this.state.lastSyncAt = Date.now();
        this.state.connected = true;
      }
      finish(200, '{"ok":true}');
    });

    conn.on('close', () => {
      if (!finished) {
        finished = true;
        if (timeoutId !== -1) {
          clearTimeout(timeoutId);
          timeoutId = -1;
        }
      }
      chunks = [];
      this.removeConnection(conn);
    });
  }

  private respond(conn: socket.TCPSocketConnection, code: number, body: string): void {
    const bodyBytes = SyncService.encodeUtf8(body);
    const status = code === 200 ? 'OK' : code === 400 ? 'Bad Request'
      : code === 408 ? 'Request Timeout' : 'Service Unavailable';
    const header = `HTTP/1.1 ${code} ${status}\r\n`
      + 'Content-Type: application/json\r\n'
      + `Content-Length: ${bodyBytes.length}\r\n`
      + 'Connection: close\r\n\r\n';
    const all = SyncService.concat(SyncService.encodeUtf8(header), bodyBytes);

    conn.send({ data: all.buffer } as socket.TCPSendOptions)
      .then(() => {
        this.closeConnection(conn);
      })
      .catch(() => {
        this.closeConnection(conn);
      });
  }

  private closeConnection(conn: socket.TCPSocketConnection): void {
    try {
      conn.close().catch(() => {
        // ignore a connection that is already closed
      });
    } catch (e) {
      // ignore
    }
  }

  private removeConnection(conn: socket.TCPSocketConnection): void {
    for (let i = 0; i < this.connections.length; i++) {
      if (this.connections[i] === conn) {
        this.connections.splice(i, 1);
        return;
      }
    }
  }

  private static parseHeaders(text: string): ParsedHeaders | null {
    const lines = text.split('\r\n');
    if (lines.length < 2) {
      return null;
    }

    const requestParts = lines[0].split(' ');
    if (requestParts.length < 2 || requestParts.length > 3
        || requestParts[0] !== 'POST' || requestParts[1] !== '/sync'
        || (requestParts.length === 3 && !requestParts[2].startsWith('HTTP/'))) {
      return null;
    }

    let contentLength = -1;
    for (let i = 1; i < lines.length; i++) {
      const line = lines[i];
      const separator = line.indexOf(':');
      if (separator <= 0) {
        return null;
      }
      const name = line.substring(0, separator).trim().toLowerCase();
      const value = line.substring(separator + 1).trim();
      if (name === 'content-length') {
        if (contentLength >= 0) {
          return null;
        }
        const parsed = SyncService.parseContentLength(value);
        if (parsed === null) {
          return null;
        }
        contentLength = parsed;
      } else if (name === 'transfer-encoding') {
        return null;
      }
    }

    return contentLength < 0 ? null : { contentLength: contentLength };
  }

  private static parseContentLength(text: string): number | null {
    if (text.length === 0) {
      return null;
    }
    let value = 0;
    for (let i = 0; i < text.length; i++) {
      const code = text.charCodeAt(i);
      if (code < 0x30 || code > 0x39) {
        return null;
      }
      value = value * 10 + code - 0x30;
      if (value > MAX_BODY_BYTES) {
        return null;
      }
    }
    return value;
  }

  private static readRange(chunks: Uint8Array[], start: number, length: number): Uint8Array {
    const output = new Uint8Array(length);
    let chunkStart = 0;
    let outputOffset = 0;
    const end = start + length;

    for (let i = 0; i < chunks.length && outputOffset < length; i++) {
      const chunk = chunks[i];
      const chunkEnd = chunkStart + chunk.length;
      const copyStart = Math.max(start, chunkStart);
      const copyEnd = Math.min(end, chunkEnd);
      if (copyStart < copyEnd) {
        output.set(chunk.subarray(copyStart - chunkStart, copyEnd - chunkStart), outputOffset);
        outputOffset += copyEnd - copyStart;
      }
      chunkStart = chunkEnd;
    }
    return output;
  }

  private static decodeAscii(bytes: Uint8Array): string | null {
    const chars: string[] = [];
    for (let i = 0; i < bytes.length; i++) {
      if (bytes[i] > 0x7F || bytes[i] === 0) {
        return null;
      }
      chars.push(String.fromCharCode(bytes[i]));
    }
    return chars.join('');
  }

  private static decodeUtf8Strict(bytes: Uint8Array): string | null {
    const chars: string[] = [];
    let i = 0;

    while (i < bytes.length) {
      const first = bytes[i];
      let codePoint = 0;
      let width = 0;
      let minimum = 0;

      if (first <= 0x7F) {
        codePoint = first;
        width = 1;
        minimum = 0;
      } else if (first >= 0xC2 && first <= 0xDF) {
        codePoint = first & 0x1F;
        width = 2;
        minimum = 0x80;
      } else if (first >= 0xE0 && first <= 0xEF) {
        codePoint = first & 0x0F;
        width = 3;
        minimum = 0x800;
      } else if (first >= 0xF0 && first <= 0xF4) {
        codePoint = first & 0x07;
        width = 4;
        minimum = 0x10000;
      } else {
        return null;
      }

      if (i + width > bytes.length) {
        return null;
      }
      for (let j = 1; j < width; j++) {
        const continuation = bytes[i + j];
        if ((continuation & 0xC0) !== 0x80) {
          return null;
        }
        codePoint = (codePoint << 6) | (continuation & 0x3F);
      }
      if (codePoint < minimum || codePoint > 0x10FFFF
          || (codePoint >= 0xD800 && codePoint <= 0xDFFF)) {
        return null;
      }

      if (codePoint <= 0xFFFF) {
        chars.push(String.fromCharCode(codePoint));
      } else {
        const adjusted = codePoint - 0x10000;
        chars.push(String.fromCharCode(0xD800 + (adjusted >> 10),
          0xDC00 + (adjusted & 0x3FF)));
      }
      i += width;
    }
    return chars.join('');
  }

  private static concat(a: Uint8Array, b: Uint8Array): Uint8Array {
    const out = new Uint8Array(a.length + b.length);
    out.set(a, 0);
    out.set(b, a.length);
    return out;
  }

  private static encodeUtf8(s: string): Uint8Array {
    const arr = new Uint8Array(SyncService.utf8ByteLength(s));
    let pos = 0;

    for (let i = 0; i < s.length; i++) {
      let codePoint = s.charCodeAt(i);
      if (codePoint >= 0xD800 && codePoint <= 0xDBFF) {
        if (i + 1 < s.length) {
          const low = s.charCodeAt(i + 1);
          if (low >= 0xDC00 && low <= 0xDFFF) {
            codePoint = 0x10000 + ((codePoint - 0xD800) << 10) + (low - 0xDC00);
            i++;
          } else {
            codePoint = 0xFFFD;
          }
        } else {
          codePoint = 0xFFFD;
        }
      } else if (codePoint >= 0xDC00 && codePoint <= 0xDFFF) {
        codePoint = 0xFFFD;
      }

      if (codePoint <= 0x7F) {
        arr[pos++] = codePoint;
      } else if (codePoint <= 0x7FF) {
        arr[pos++] = 0xC0 | (codePoint >> 6);
        arr[pos++] = 0x80 | (codePoint & 0x3F);
      } else if (codePoint <= 0xFFFF) {
        arr[pos++] = 0xE0 | (codePoint >> 12);
        arr[pos++] = 0x80 | ((codePoint >> 6) & 0x3F);
        arr[pos++] = 0x80 | (codePoint & 0x3F);
      } else {
        arr[pos++] = 0xF0 | (codePoint >> 18);
        arr[pos++] = 0x80 | ((codePoint >> 12) & 0x3F);
        arr[pos++] = 0x80 | ((codePoint >> 6) & 0x3F);
        arr[pos++] = 0x80 | (codePoint & 0x3F);
      }
    }
    return arr;
  }

  private static utf8ByteLength(s: string): number {
    let length = 0;
    for (let i = 0; i < s.length; i++) {
      let codePoint = s.charCodeAt(i);
      if (codePoint >= 0xD800 && codePoint <= 0xDBFF && i + 1 < s.length) {
        const low = s.charCodeAt(i + 1);
        if (low >= 0xDC00 && low <= 0xDFFF) {
          codePoint = 0x10000 + ((codePoint - 0xD800) << 10) + (low - 0xDC00);
          i++;
        } else {
          codePoint = 0xFFFD;
        }
      } else if (codePoint >= 0xD800 && codePoint <= 0xDFFF) {
        codePoint = 0xFFFD;
      }
      length += codePoint <= 0x7F ? 1 : codePoint <= 0x7FF ? 2 : codePoint <= 0xFFFF ? 3 : 4;
    }
    return length;
  }
}
