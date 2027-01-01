import connection from '@ohos.net.connection';
import { SyncService, SyncState } from '../service/SyncService';
import { RadarPlayer, SyncSnapshot, colorFromHex } from '../model/Radar';

/** Radar view constants. */
const RANGE_DEFAULT = 30;
const DOT_RADIUS = 4;

@Entry
@Component
struct Index {
  @State status: string = '等待客户端连接...';
  @State radarPlayers: RadarPlayer[] = [];
  @State radarYaw: number = 0;
  @State radarRange: number = RANGE_DEFAULT;
  @State coordsText: string = '';
  @State notificationsText: string = '';
  @State potionsText: string = '';
  @State userInfo: string = '';
  @State armorText: string = '';
  @State connected: boolean = false;
  /** Phone's Wi-Fi IP (shown so you can type it into the client's wireless address). */
  @State localIp: string = '';

  private canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D();
  private timerId: number = -1;
  private service: SyncService = SyncService.getInstance();
  /** Canvas size measured by onAreaChange (the context width/height can lag). */
  private canvasW: number = 0;
  private canvasH: number = 0;
  /** Square radar size = min(available width, available height). */
  @State radarSide: number = 0;
  /** Left column's available area (set by onAreaChange). */
  private leftW: number = 0;
  private leftH: number = 0;

  aboutToAppear(): void {
    this.service.start();
    this.loadLocalIp();
    this.timerId = setInterval(() => {
      this.refresh();
    }, 200);
  }

  /** Reads the phone's Wi-Fi IP so you can enter it in the client. */
  private loadLocalIp(): void {
    try {
      const netHandle = connection.getDefaultNetSync();

      if (netHandle === null || netHandle.netId === 0) {
        this.localIp = '无网络';
        return;
      }

      const props = connection.getConnectionPropertiesSync(netHandle);

      if (props !== null && props.linkAddresses !== undefined) {
        for (let i = 0; i < props.linkAddresses.length; i++) {
          const addr = props.linkAddresses[i].address.address;

          if (addr !== undefined && addr !== null && addr.indexOf(':') < 0
              && addr !== '127.0.0.1') {
            this.localIp = `${addr}`;
            return;
          }
        }
      }

      this.localIp = '未找到局域网 IP';
    } catch (e) {
      this.localIp = '';
    }
  }

  aboutToDisappear(): void {
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private refresh(): void {
    const state: SyncState = this.service.state;
    const now = Date.now();
    const snapshot: SyncSnapshot | null = state.latest;

    if (state.error !== '') {
      state.clearSnapshot();
      this.clearRenderedState(`同步服务错误：${state.error}`);
      return;
    }

    if (!this.service.isRunning()) {
      state.clearSnapshot();
      this.clearRenderedState('同步服务未启动');
      return;
    }

    if (snapshot === null || state.lastSyncAt <= 0 || now - state.lastSyncAt > 5000) {
      state.clearSnapshot();
      this.clearRenderedState('等待客户端连接...');
      return;
    }

    try {
      this.renderSnapshot(snapshot);
    } catch (e) {
      state.clearSnapshot();
      this.clearRenderedState('数据异常，等待客户端连接...');
    }
  }

  private renderSnapshot(snapshot: SyncSnapshot): void {
    this.connected = true;
    this.status = '已连接 · 实时同步中';

    // Radar
    this.radarPlayers = snapshot.radar.players;
    this.radarYaw = snapshot.radar.yaw;
    this.radarRange = snapshot.radar.range > 0 ? snapshot.radar.range : RANGE_DEFAULT;

    let coords = '';
    for (let i = 0; i < this.radarPlayers.length; i++) {
      const p = this.radarPlayers[i];
      coords += `${p.name}  (${p.dx.toFixed(1)}, ${p.dy.toFixed(1)}, ${p.dz.toFixed(1)})\n`;
    }
    this.coordsText = coords;

    // Notifications
    let notes = '';
    for (let i = 0; i < snapshot.notifications.length; i++) {
      const n = snapshot.notifications[i];
      notes += `[${n.type}] ${n.title}: ${n.message}\n`;
    }
    this.notificationsText = notes;

    // HUD
    this.userInfo = snapshot.hud.userinfo;

    let potions = '';
    for (let i = 0; i < snapshot.hud.potions.length; i++) {
      const p = snapshot.hud.potions[i];
      const seconds = Math.floor(p.duration / 20);
      potions += `${p.name} x ${p.level}  ${Math.floor(seconds / 60)}:${(seconds % 60).toString().padStart(2, '0')}\n`;
    }
    this.potionsText = potions;

    let armor = '';
    for (let i = 0; i < snapshot.hud.armor.length; i++) {
      const a = snapshot.hud.armor[i];
      armor += `${a.name}  ${a.damage}/${a.maxDamage}\n`;
    }
    this.armorText = armor;

    // Redraw the radar canvas.
    this.drawRadar();
  }

  private clearRenderedState(nextStatus: string): void {
    this.connected = false;
    this.status = nextStatus;
    this.radarPlayers = [];
    this.radarYaw = 0;
    this.radarRange = RANGE_DEFAULT;
    this.coordsText = '';
    this.notificationsText = '';
    this.potionsText = '';
    this.userInfo = '';
    this.armorText = '';
    this.drawRadar();
  }

  private drawRadar(): void {
    const ctx = this.canvasCtx;
    const w = this.canvasW > 0 ? this.canvasW : ctx.width;
    const h = this.canvasH > 0 ? this.canvasH : ctx.height;

    if (w <= 0 || h <= 0) {
      return;
    }

    const size = Math.min(w, h);
    const left = (w - size) / 2;
    const top = (h - size) / 2;

    // Wipe the whole canvas (not just the square) so no stale pixels remain.
    ctx.clearRect(0, 0, w, h);

    // Black background across the entire canvas (avoids the default white fill).
    ctx.fillStyle = '#000000';
    ctx.fillRect(0, 0, w, h);

    // Centre crosshair.
    const cx = left + size / 2;
    const cy = top + size / 2;
    ctx.strokeStyle = 'rgba(255,255,255,0.4)';
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.moveTo(cx, top);
    ctx.lineTo(cx, top + size);
    ctx.moveTo(left, cy);
    ctx.lineTo(left + size, cy);
    ctx.stroke();

    const radius = size / 2;
    const range = Number.isFinite(this.radarRange) && this.radarRange > 0
      ? this.radarRange : RANGE_DEFAULT;
    const yawRad = (-this.radarYaw) * Math.PI / 180;

    for (let i = 0; i < this.radarPlayers.length; i++) {
      const p = this.radarPlayers[i];

      // Same orientation as the Android app / the in-game radar:
      // rotate by yaw then flip 180 degrees.
      const rx = -(p.dx * Math.cos(yawRad) - p.dz * Math.sin(yawRad));
      const rz = -(p.dx * Math.sin(yawRad) + p.dz * Math.cos(yawRad));

      const mx = cx + (rx / range) * radius;
      const my = cy + (rz / range) * radius;

      if (mx < left || mx > left + size || my < top || my > top + size) {
        continue;
      }

      ctx.fillStyle = Index.hexCss(colorFromHex(p.color));
      ctx.beginPath();
      ctx.arc(mx, my, DOT_RADIUS, 0, Math.PI * 2);
      ctx.fill();
    }
  }

  private static hexCss(argb: number): string {
    const r = (argb >> 16) & 0xFF;
    const g = (argb >> 8) & 0xFF;
    const b = argb & 0xFF;
    return `rgb(${r},${g},${b})`;
  }

  build() {
    Row() {
      // ---- left: radar + coordinates ----
      Column() {
        Text(this.status)
          .fontSize(14)
          .fontColor('#8A8AFF')
          .width('100%')

        Text(this.localIp !== '' ? `本机 IP: ${this.localIp}` : '')
          .fontSize(12)
          .fontColor('#B0B0B0')
          .width('100%')

        Stack() {
          Canvas(this.canvasCtx)
            .width(this.radarSide)
            .height(this.radarSide)
            .backgroundColor(Color.Black)
            .onReady(() => {
              this.drawRadar();
            })
        }
        .width('100%')
        .layoutWeight(1)
        .margin({ top: 8 })
        .onAreaChange((oldValue: Area, newValue: Area) => {
          // Available space for the radar: keep it square and as large as fits.
          this.leftW = Number(newValue.width);
          this.leftH = Number(newValue.height);

          const side = Math.min(this.leftW, this.leftH);
          this.radarSide = side;

          this.canvasW = side;
          this.canvasH = side;
          this.drawRadar();
        })

        Text(this.coordsText)
          .fontSize(13)
          .fontColor(Color.White)
          .width('100%')
          .margin({ top: 8 })
      }
      .layoutWeight(1)
      .height('100%')
      .padding(12)
      .alignItems(HorizontalAlign.Start)

      // ---- right: info panels ----
      Scroll() {
        Column() {
          Text('User Info')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
          Text(this.userInfo)
            .fontSize(13)
            .fontColor(Color.White)
            .width('100%')

          Text('Notifications')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .margin({ top: 8 })
          Text(this.notificationsText)
            .fontSize(13)
            .fontColor(Color.White)
            .width('100%')

          Text('Potion Effects')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .margin({ top: 8 })
          Text(this.potionsText)
            .fontSize(13)
            .fontColor(Color.White)
            .width('100%')

          Text('Armor')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .margin({ top: 8 })
          Text(this.armorText)
            .fontSize(13)
            .fontColor(Color.White)
            .width('100%')

          Row() {
            Button('Start')
              .layoutWeight(1)
              .onClick(() => {
                this.service.start();
              })
            Button('Stop')
              .layoutWeight(1)
              .margin({ left: 8 })
              .onClick(() => {
                this.service.stop();
              })
          }
          .width('100%')
          .margin({ top: 12 })
        }
        .width('100%')
        .padding(12)
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#1E1E1E')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
