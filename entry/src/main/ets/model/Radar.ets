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

export interface ParsedSyncPayload {
  hide: boolean;
  snapshot: SyncSnapshot | null;
}

const DEFAULT_RANGE = 30;
const MAX_RANGE = 10000;
const MAX_COORDINATE = 1000000;
const MAX_TEXT_LENGTH = 2048;
const MAX_ITEM_TEXT_LENGTH = 512;
const MAX_PLAYERS = 128;
const MAX_NOTIFICATIONS = 64;
const MAX_ARMOR_ITEMS = 8;
const MAX_POTIONS = 64;

function isRecord(value: Object | null | undefined): boolean {
  return value !== null && value !== undefined && typeof value === 'object' && !Array.isArray(value);
}

function asRecord(value: Object | null | undefined): Record<string, Object> {
  if (isRecord(value)) {
    return value as Record<string, Object>;
  }
  return {};
}

function readString(value: Object | null | undefined, fallback: string, maxLength: number): string {
  if (typeof value !== 'string') {
    return fallback;
  }
  return value.length > maxLength ? value.substring(0, maxLength) : value;
}

function readBoolean(value: Object | null | undefined, fallback: boolean): boolean {
  return typeof value === 'boolean' ? value : fallback;
}

function readNumber(value: Object | null | undefined, fallback: number,
                   minimum: number, maximum: number): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) {
    return fallback;
  }
  if (value < minimum) {
    return minimum;
  }
  if (value > maximum) {
    return maximum;
  }
  return value;
}

function readNonNegativeInteger(value: Object | null | undefined, fallback: number,
                                maximum: number): number {
  const numberValue = readNumber(value, fallback, 0, maximum);
  return numberValue < 0 ? 0 : Math.floor(numberValue);
}

function isHexColor(value: string): boolean {
  if (value.length !== 7 || value.charCodeAt(0) !== 0x23) {
    return false;
  }
  for (let i = 1; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if (!((code >= 0x30 && code <= 0x39)
          || (code >= 0x41 && code <= 0x46)
          || (code >= 0x61 && code <= 0x66))) {
      return false;
    }
  }
  return true;
}

function readRange(value: Object | null | undefined): number {
  if (typeof value !== 'number' || !Number.isFinite(value) || value <= 0) {
    return DEFAULT_RANGE;
  }
  return value > MAX_RANGE ? MAX_RANGE : value;
}

function readArray(value: Object | null | undefined, maximum: number): Object[] {
  if (!Array.isArray(value)) {
    return [];
  }
  const source: Object[] = value as Object[];
  return source.length > maximum ? source.slice(0, maximum) : source;
}

function parsePlayers(value: Object | null | undefined): RadarPlayer[] {
  const players: RadarPlayer[] = [];
  const source = readArray(value, MAX_PLAYERS);

  for (let i = 0; i < source.length; i++) {
    if (!isRecord(source[i])) {
      continue;
    }
    const item = source[i] as Record<string, Object>;
    const color = readString(item['color'], '#FFFFFF', 7);
    players.push({
      name: readString(item['name'], '', MAX_ITEM_TEXT_LENGTH),
      dx: readNumber(item['dx'], 0, -MAX_COORDINATE, MAX_COORDINATE),
      dy: readNumber(item['dy'], 0, -MAX_COORDINATE, MAX_COORDINATE),
      dz: readNumber(item['dz'], 0, -MAX_COORDINATE, MAX_COORDINATE),
      color: isHexColor(color) ? color : '#FFFFFF',
    });
  }
  return players;
}

function parseNotifications(value: Object | null | undefined): NotificationItem[] {
  const notifications: NotificationItem[] = [];
  const source = readArray(value, MAX_NOTIFICATIONS);

  for (let i = 0; i < source.length; i++) {
    if (!isRecord(source[i])) {
      continue;
    }
    const item = source[i] as Record<string, Object>;
    notifications.push({
      title: readString(item['title'], '', MAX_ITEM_TEXT_LENGTH),
      message: readString(item['message'], '', MAX_ITEM_TEXT_LENGTH),
      type: readString(item['type'], '', MAX_ITEM_TEXT_LENGTH),
      delay: readNonNegativeInteger(item['delay'], 0, 86400000),
    });
  }
  return notifications;
}

function parseArmor(value: Object | null | undefined): ArmorItem[] {
  const armor: ArmorItem[] = [];
  const source = readArray(value, MAX_ARMOR_ITEMS);

  for (let i = 0; i < source.length; i++) {
    if (!isRecord(source[i])) {
      continue;
    }
    const item = source[i] as Record<string, Object>;
    armor.push({
      slot: readNonNegativeInteger(item['slot'], 0, 8),
      name: readString(item['name'], '', MAX_ITEM_TEXT_LENGTH),
      damage: readNonNegativeInteger(item['damage'], 0, 1000000000),
      maxDamage: readNonNegativeInteger(item['maxDamage'], 0, 1000000000),
      stackSize: readNonNegativeInteger(item['stackSize'], 0, 1000000),
    });
  }
  return armor;
}

function parsePotions(value: Object | null | undefined): PotionItem[] {
  const potions: PotionItem[] = [];
  const source = readArray(value, MAX_POTIONS);

  for (let i = 0; i < source.length; i++) {
    if (!isRecord(source[i])) {
      continue;
    }
    const item = source[i] as Record<string, Object>;
    potions.push({
      name: readString(item['name'], '', MAX_ITEM_TEXT_LENGTH),
      level: readNonNegativeInteger(item['level'], 0, 255),
      duration: readNonNegativeInteger(item['duration'], 0, 2147483647),
    });
  }
  return potions;
}

function parseSnapshotObject(json: Record<string, Object>): SyncSnapshot {
  const hud = asRecord(json['hud']);
  const radar = asRecord(json['radar']);

  return {
    ts: readNumber(json['ts'], 0, 0, 9000000000000000),
    hud: {
      userinfo: readString(hud['userinfo'], '', MAX_TEXT_LENGTH),
      armor: parseArmor(hud['armor']),
      potions: parsePotions(hud['potions']),
    },
    notifications: parseNotifications(json['notifications']),
    radar: {
      active: readBoolean(radar['active'], false),
      range: readRange(radar['range']),
      yaw: readNumber(radar['yaw'], 0, -360, 360),
      players: parsePlayers(radar['players']),
    },
  };
}

function parseRoot(text: string): Record<string, Object> | null {
  try {
    const parsed: Object = JSON.parse(text) as Object;
    return isRecord(parsed) ? parsed as Record<string, Object> : null;
  } catch (e) {
    return null;
  }
}

function isHideOnly(json: Record<string, Object>): boolean {
  const keys = Object.keys(json);
  return keys.length === 1 && json['hide'] === true;
}

/** Parses one "#RRGGBB" string into 0xFFRRGGBB, falling back to white. */
export function colorFromHex(color: string): number {
  if (typeof color !== 'string' || color.length !== 7 || color.charCodeAt(0) !== 0x23) {
    return 0xFFFFFFFF;
  }

  let parsed = 0;
  for (let i = 1; i < color.length; i++) {
    const code = color.charCodeAt(i);
    let digit = -1;
    if (code >= 0x30 && code <= 0x39) {
      digit = code - 0x30;
    } else if (code >= 0x41 && code <= 0x46) {
      digit = code - 0x41 + 10;
    } else if (code >= 0x61 && code <= 0x66) {
      digit = code - 0x61 + 10;
    }
    if (digit < 0) {
      return 0xFFFFFFFF;
    }
    parsed = parsed * 16 + digit;
  }
  return 0xFF000000 | parsed;
}

/** Parses a JSON body and distinguishes a valid hide-only message from a snapshot. */
export function parseSyncPayload(text: string): ParsedSyncPayload | null {
  const json = parseRoot(text);
  if (json === null) {
    return null;
  }
  if (Object.keys(json).indexOf('hide') >= 0) {
    return isHideOnly(json) ? { hide: true, snapshot: null } : null;
  }
  return { hide: false, snapshot: parseSnapshotObject(json) };
}

/** Parses the JSON the client posts. Returns null when it is not a snapshot. */
export function parseSnapshot(text: string): SyncSnapshot | null {
  const payload = parseSyncPayload(text);
  return payload === null || payload.hide ? null : payload.snapshot;
}
