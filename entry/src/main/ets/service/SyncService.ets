/**
 * Local HTTP server the PC client reaches through
 * `adb forward tcp:18877 tcp:18877` (HarmonyOS supports the same adb/hdc forwarding).
 *
 * Listens on 0.0.0.0:18877 with a raw TCP socket (no HTTP framework needed):
 * reads a POST /sync request, keeps the latest JSON snapshot in a singleton so
 * the page can render it.
 */
import socket from '@ohos.net.socket';
import { parseSnapshot, SyncSnapshot } from '../model/Radar';

const PORT = 18877;

/** Latest snapshot + connection state (read by the page on a timer). */
export class SyncState {
  latest: SyncSnapshot | null = null;
  lastSyncAt: number = 0;
  connected: boolean = false;
}

export class SyncService {
  private static instance: SyncService | null = null;
  private server: socket.TCPSocketServer | null = null;
  private running: boolean = false;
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
    this.running = true;

    try {
      const server = socket.constructTCPSocketServerInstance();
      this.server = server;

      server.on('connect', (conn: socket.TCPSocketConnection) => {
        this.handleConnection(conn);
      });

      server.listen({ address: '0.0.0.0', port: PORT, family: 1 } as socket.NetAddress)
        .then(() => {
        })
        .catch(() => {
          this.running = false;
        });
    } catch (e) {
      this.running = false;
    }
  }

  stop(): void {
    this.running = false;
    try {
      if (this.server !== null) {
        this.server.close();
        this.server = null;
      }
    } catch (e) {
      // ignore
    }
    this.state.connected = false;
  }

  private handleConnection(conn: socket.TCPSocketConnection): void {
    let buffer: Uint8Array = new Uint8Array(0);

    conn.on('message', (info: socket.SocketMessageInfo) => {
      const chunk = new Uint8Array(info.message);
      buffer = SyncService.concat(buffer, chunk);

      // tryHandleRequest returns true when a complete request was consumed.
      if (this.tryHandleRequest(conn, buffer)) {
        buffer = new Uint8Array(0);
      }
    });

    conn.on('close', () => {
      buffer = new Uint8Array(0);
    });
  }

  /** Returns true once a complete request has been handled. */
  private tryHandleRequest(conn: socket.TCPSocketConnection, buffer: Uint8Array): boolean {
    const text = SyncService.decodeUtf8(buffer);

    if (!text.startsWith('POST /sync')) {
      return false;
    }

    const headerEnd = text.indexOf('\r\n\r\n');

    if (headerEnd < 0) {
      return false;
    }

    const header = text.substring(0, headerEnd);
    const bodyText = text.substring(headerEnd + 4);

    let contentLength = 0;
    const lines = header.split('\r\n');

    for (let i = 1; i < lines.length; i++) {
      if (lines[i].toLowerCase().startsWith('content-length:')) {
        contentLength = Number.parseInt(lines[i].substring(15).trim());
      }
    }

    // Content-Length is a byte count, so wait until the whole body arrived.
    if (SyncService.utf8ByteLength(bodyText) < contentLength) {
      return false;
    }

    const snapshot = parseSnapshot(bodyText);

    if (snapshot !== null) {
      this.state.latest = snapshot;
      this.state.lastSyncAt = Date.now();
      this.state.connected = true;
    }

    // "hide"-only messages still get acknowledged.
    this.respond(conn, 200, '{"ok":true}');
    return true;
  }

  private respond(conn: socket.TCPSocketConnection, code: number, body: string): void {
    const bodyBytes = SyncService.encodeUtf8(body);
    const status = code === 200 ? 'OK' : 'Bad Request';
    const header = `HTTP/1.1 ${code} ${status}\r\n`
      + `Content-Type: application/json\r\n`
      + `Content-Length: ${bodyBytes.length}\r\n`
      + `Connection: close\r\n\r\n`;
    const all = SyncService.concat(SyncService.encodeUtf8(header), bodyBytes);

    conn.send({ data: all.buffer } as socket.TCPSendOptions)
      .then(() => {
      })
      .catch(() => {
      });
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
      const code = s.charCodeAt(i);

      if (code < 0x80) {
        arr[pos++] = code;
      } else if (code < 0x800) {
        arr[pos++] = 0xC0 | (code >> 6);
        arr[pos++] = 0x80 | (code & 0x3F);
      } else {
        arr[pos++] = 0xE0 | (code >> 12);
        arr[pos++] = 0x80 | ((code >> 6) & 0x3F);
        arr[pos++] = 0x80 | (code & 0x3F);
      }
    }

    return arr;
  }

  private static utf8ByteLength(s: string): number {
    let n = 0;

    for (let i = 0; i < s.length; i++) {
      const code = s.charCodeAt(i);
      n += code < 0x80 ? 1 : code < 0x800 ? 2 : 3;
    }

    return n;
  }

  private static decodeUtf8(bytes: Uint8Array): string {
    let s = '';
    let i = 0;

    while (i < bytes.length) {
      const b = bytes[i];

      if (b < 0x80) {
        s += String.fromCharCode(b);
        i += 1;
      } else if ((b & 0xE0) === 0xC0 && i + 1 < bytes.length) {
        s += String.fromCharCode(((b & 0x1F) << 6) | (bytes[i + 1] & 0x3F));
        i += 2;
      } else if ((b & 0xF0) === 0xE0 && i + 2 < bytes.length) {
        s += String.fromCharCode(((b & 0x0F) << 12) | ((bytes[i + 1] & 0x3F) << 6) | (bytes[i + 2] & 0x3F));
        i += 3;
      } else {
        i += 1;
      }
    }

    return s;
  }
}
