/**
 * Data model for the snapshot the PC client pushes to /sync.
 * Mirrors the JSON protocol used by the Android app.
 */

export interface RadarPlayer {
  name: string;
  dx: number;
  dy: number;
  dz: number;
  color: string; // "#RRGGBB" from the player tab list
}

export interface RadarData {
  active: boolean;
  range: number;
  yaw: number;
  players: RadarPlayer[];
}

export interface NotificationItem {
  title: string;
  message: string;
  type: string;
  delay: number;
}

export interface ArmorItem {
  slot: number;
  name: string;
  damage: number;
  maxDamage: number;
  stackSize: number;
}

export interface PotionItem {
  name: string;
  level: number;
  duration: number;
}

export interface HudData {
  userinfo: string;
  armor: ArmorItem[];
  potions: PotionItem[];
}

export interface SyncSnapshot {
  ts: number;
  hud: HudData;
  notifications: NotificationItem[];
  radar: RadarData;
}

/** Parses one "#RRGGBB" string into 0xFFRRGGBB, falling back to white. */
export function colorFromHex(color: string): number {
  if (color !== undefined && color !== null && color.length === 7 && color.startsWith('#')) {
    const parsed: number = Number.parseInt(color.substring(1), 16);
    if (!Number.isNaN(parsed)) {
      return 0xFF000000 | parsed;
    }
  }
  return 0xFFFFFFFF;
}

/** Parses the JSON the client posts. Returns null when it is not a snapshot. */
export function parseSnapshot(text: string): SyncSnapshot | null {
  try {
    const json: Record<string, Object> = JSON.parse(text) as Record<string, Object>;

    if (json === null || json === undefined) {
      return null;
    }

    // "hide" only messages carry no snapshot.
    if (json['hide'] !== undefined) {
      return null;
    }

    const hud: Record<string, Object> = (json['hud'] ?? {}) as Record<string, Object>;
    const radar: Record<string, Object> = (json['radar'] ?? {}) as Record<string, Object>;

    const players: RadarPlayer[] = (radar['players'] ?? []) as RadarPlayer[];
    const notifications: NotificationItem[] = (json['notifications'] ?? []) as NotificationItem[];
    const armor: ArmorItem[] = (hud['armor'] ?? []) as ArmorItem[];
    const potions: PotionItem[] = (hud['potions'] ?? []) as PotionItem[];

    const snapshot: SyncSnapshot = {
      ts: Number(json['ts'] ?? 0),
      hud: {
        userinfo: String((hud['userinfo'] ?? '') as string),
        armor: armor,
        potions: potions,
      },
      notifications: notifications,
      radar: {
        active: Boolean(radar['active'] ?? false),
        range: Number(radar['range'] ?? 30),
        yaw: Number(radar['yaw'] ?? 0),
        players: players,
      },
    };

    return snapshot;
  } catch (e) {
    return null;
  }
}
