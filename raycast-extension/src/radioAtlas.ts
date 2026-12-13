import { execFile } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

export interface Station {
  readonly uuid: string;
  readonly name: string;
  readonly url: string;
  readonly country: string;
  readonly countryCode: string;
  readonly tags: string;
  readonly codec: string;
  readonly bitrate: number;
  readonly favicon: string;
}

export type PlaybackStatus = "idle" | "loading" | "playing" | "paused" | "stopped" | "failed";

export interface NowPlayingSnapshot {
  readonly status: PlaybackStatus;
  readonly station: Station | null;
  readonly trackTitle: string;
  readonly trackArtist: string;
  readonly volume: number;
  readonly isMuted: boolean;
  readonly outputName: string;
  readonly isAirPlay: boolean;
}

export interface SavedRadioState {
  readonly favorites: Station[];
  readonly recent: Station[];
  readonly volume: number;
  readonly isMuted: boolean;
}

export type LoadStateResult =
  | { readonly kind: "ok"; readonly state: SavedRadioState }
  | { readonly kind: "missing"; readonly path: string }
  | { readonly kind: "error"; readonly message: string };

const APP_SUPPORT_DIR = path.join(os.homedir(), "Library", "Application Support", "RadioAtlas");
export const STATE_FILE_PATH = path.join(APP_SUPPORT_DIR, "state.json");
export const NOW_PLAYING_PATH = path.join(APP_SUPPORT_DIR, "now-playing.json");

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function readString(obj: Record<string, unknown>, key: string, fallback = ""): string {
  const val = obj[key];
  return typeof val === "string" ? val : fallback;
}

function readNumber(obj: Record<string, unknown>, key: string, fallback = 0): number {
  const val = obj[key];
  return typeof val === "number" && Number.isFinite(val) ? val : fallback;
}

function readBoolean(obj: Record<string, unknown>, key: string, fallback = false): boolean {
  const val = obj[key];
  return typeof val === "boolean" ? val : fallback;
}

function parseStation(value: unknown): Station | null {
  if (!isRecord(value)) return null;
  const uuid = readString(value, "uuid");
  const url = readString(value, "url");
  if (!uuid || !url) return null;
  return {
    uuid,
    name: readString(value, "name", "Unknown station") || "Unknown station",
    url,
    country: readString(value, "country"),
    countryCode: readString(value, "countryCode").toUpperCase(),
    tags: readString(value, "tags"),
    codec: readString(value, "codec"),
    bitrate: Math.max(0, Math.round(readNumber(value, "bitrate", 0))),
    favicon: readString(value, "favicon"),
  };
}

function parseStationList(value: unknown): Station[] {
  if (!Array.isArray(value)) return [];
  const result: Station[] = [];
  for (const item of value) {
    const parsed = parseStation(item);
    if (parsed !== null) {
      result.push(parsed);
    }
  }
  return result;
}

function parsePlaybackStatus(raw: string): PlaybackStatus {
  switch (raw) {
    case "loading":
    case "playing":
    case "paused":
    case "stopped":
    case "failed":
    case "idle":
      return raw;
    default:
      return "idle";
  }
}

export function loadSavedRadioState(): LoadStateResult {
  if (!fs.existsSync(STATE_FILE_PATH)) {
    return { kind: "missing", path: STATE_FILE_PATH };
  }
  try {
    const raw = fs.readFileSync(STATE_FILE_PATH, "utf8");
    const parsed: unknown = JSON.parse(raw);
    if (!isRecord(parsed)) {
      return { kind: "error", message: "Saved state is not a JSON object." };
    }
    return {
      kind: "ok",
      state: {
        favorites: parseStationList(parsed.favorites),
        recent: parseStationList(parsed.recent),
        volume: readNumber(parsed, "volume", 70),
        isMuted: readBoolean(parsed, "isMuted", false),
      },
    };
  } catch (error) {
    const detail = error instanceof Error ? error.message : "Unknown error";
    return { kind: "error", message: detail };
  }
}

export function loadNowPlaying(): NowPlayingSnapshot | null {
  if (!fs.existsSync(NOW_PLAYING_PATH)) return null;
  try {
    const raw = fs.readFileSync(NOW_PLAYING_PATH, "utf8");
    const parsed: unknown = JSON.parse(raw);
    if (!isRecord(parsed)) return null;
    return {
      status: parsePlaybackStatus(readString(parsed, "status", "idle")),
      station: parseStation(parsed.station),
      trackTitle: readString(parsed, "trackTitle"),
      trackArtist: readString(parsed, "trackArtist"),
      volume: readNumber(parsed, "volume", 70),
      isMuted: readBoolean(parsed, "isMuted", false),
      outputName: readString(parsed, "outputName"),
      isAirPlay: readBoolean(parsed, "isAirPlay", false),
    };
  } catch {
    return null;
  }
}

export function formatStationSubtitle(station: Station): string {
  const parts: string[] = [];
  if (station.country) parts.push(station.country);
  else if (station.countryCode) parts.push(station.countryCode);

  if (station.codec) parts.push(station.codec);
  if (station.bitrate > 0) parts.push(`${station.bitrate} kbps`);

  const tags = station.tags
    .split(",")
    .map((t) => t.trim())
    .filter((t) => t.length > 0)
    .slice(0, 2);
  parts.push(...tags);

  return parts.join(" · ");
}

export function formatTrackLine(snapshot: NowPlayingSnapshot): string {
  if (snapshot.trackArtist && snapshot.trackTitle) {
    return `${snapshot.trackTitle} · ${snapshot.trackArtist}`;
  }
  return snapshot.trackTitle || snapshot.trackArtist;
}

export function formatTrackCopy(snapshot: NowPlayingSnapshot): string {
  if (snapshot.trackArtist && snapshot.trackTitle) {
    return `${snapshot.trackArtist} - ${snapshot.trackTitle}`;
  }
  return snapshot.trackTitle || snapshot.trackArtist;
}

export async function sendRadioAtlasURL(
  actionUrl: string,
  options: { readonly background?: boolean } = {}
): Promise<void> {
  const args = options.background === false ? [actionUrl] : ["-g", actionUrl];
  await execFileAsync("/usr/bin/open", args);
}
