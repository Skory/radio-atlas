import { Action, ActionPanel, Color, Icon, List, Toast, closeMainWindow, showHUD, showToast } from "@raycast/api";
import { useCallback, useEffect, useMemo, useState } from "react";
import {
  NowPlayingSnapshot,
  Station,
  formatStationSubtitle,
  formatTrackLine,
  loadNowPlaying,
  loadSavedRadioState,
  sendRadioAtlasURL,
} from "./radioAtlas";

type FilterScope = "all" | "favorites" | "recent";

export default function SearchStationsCommand() {
  const [filter, setFilter] = useState<FilterScope>("all");
  const [favorites, setFavorites] = useState<Station[]>([]);
  const [recent, setRecent] = useState<Station[]>([]);
  const [nowPlaying, setNowPlaying] = useState<NowPlayingSnapshot | null>(null);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);

  const reload = useCallback(() => {
    const loaded = loadSavedRadioState();
    if (loaded.kind === "ok") {
      setFavorites(loaded.state.favorites);
      setRecent(loaded.state.recent);
      setErrorMessage(null);
    } else if (loaded.kind === "missing") {
      setFavorites([]);
      setRecent([]);
      setErrorMessage("Open Radio Atlas once and favorite or play a station to populate this list.");
    } else {
      setErrorMessage(loaded.message);
    }
    setNowPlaying(loadNowPlaying());
  }, []);

  useEffect(() => {
    reload();
  }, [reload]);

  const favoriteUUIDs = useMemo(() => new Set(favorites.map((s) => s.uuid)), [favorites]);

  const recentOnly = useMemo(() => {
    if (filter === "recent") return recent;
    return recent.filter((s) => !favoriteUUIDs.has(s.uuid));
  }, [filter, recent, favoriteUUIDs]);

  const activeUUID =
    nowPlaying && (nowPlaying.status === "playing" || nowPlaying.status === "loading" || nowPlaying.status === "paused")
      ? nowPlaying.station?.uuid ?? ""
      : "";

  async function runAction(url: string, hudMessage: string, background = true) {
    try {
      await sendRadioAtlasURL(url, { background });
      await closeMainWindow();
      await showHUD(hudMessage);
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Could not reach Radio Atlas",
        message: error instanceof Error ? error.message : "Install RadioAtlas.app into /Applications first.",
      });
    }
  }

  function renderStationItem(station: Station, sectionKey: string) {
    const isFav = favoriteUUIDs.has(station.uuid);
    const isActive = activeUUID === station.uuid;
    const isPlaying = isActive && nowPlaying?.status === "playing";

    const accessories: List.Item.Accessory[] = [];
    if (isPlaying) {
      accessories.push({
        tag: { value: "Live", color: Color.Purple },
        icon: Icon.Waveform,
      });
    } else if (isActive && nowPlaying?.status === "paused") {
      accessories.push({
        tag: { value: "Paused", color: Color.SecondaryText },
      });
    }
    if (station.countryCode) {
      accessories.push({ text: station.countryCode });
    }
    if (isFav) {
      accessories.push({ icon: { source: Icon.Star, tintColor: Color.Yellow }, tooltip: "Liked station" });
    }

    const keywords = [
      station.country,
      station.countryCode,
      station.codec,
      ...station.tags.split(",").map((t) => t.trim()),
    ].filter((k) => k.length > 0);

    return (
      <List.Item
        key={`${sectionKey}-${station.uuid}`}
        title={station.name}
        subtitle={formatStationSubtitle(station)}
        keywords={keywords}
        icon={isPlaying ? { source: Icon.Music, tintColor: Color.Purple } : Icon.Globe}
        accessories={accessories}
        actions={
          <ActionPanel>
            <ActionPanel.Section title="Playback">
              <Action
                title="Play Station"
                icon={Icon.Play}
                onAction={() => runAction(`radioatlas://play?uuid=${encodeURIComponent(station.uuid)}`, `Playing ${station.name}`)}
              />
              <Action
                title="Play & Open Radio Atlas"
                icon={Icon.Globe}
                shortcut={{ modifiers: ["cmd"], key: "return" }}
                onAction={async () => {
                  await sendRadioAtlasURL(`radioatlas://play?uuid=${encodeURIComponent(station.uuid)}`, { background: false });
                  await sendRadioAtlasURL("radioatlas://open", { background: false });
                  await closeMainWindow();
                }}
              />
              <Action
                title="Play / Pause"
                icon={Icon.PlayFilled}
                shortcut={{ modifiers: ["cmd"], key: "p" }}
                onAction={() => runAction("radioatlas://toggle", "Toggled Radio Atlas playback")}
              />
              <Action
                title="Stop Playback"
                icon={Icon.Stop}
                shortcut={{ modifiers: ["cmd"], key: "." }}
                onAction={() => runAction("radioatlas://stop", "Stopped Radio Atlas")}
              />
              <Action
                title="Tune Random Station"
                icon={Icon.Shuffle}
                shortcut={{ modifiers: ["cmd"], key: "r" }}
                onAction={() => runAction("radioatlas://random", "Tuning random station")}
              />
            </ActionPanel.Section>
            <ActionPanel.Section title="Queue & Utilities">
              <Action
                title="Next Station"
                icon={Icon.Forward}
                shortcut={{ modifiers: ["cmd"], key: "arrowRight" }}
                onAction={() => runAction("radioatlas://next", "Next station")}
              />
              <Action
                title="Previous Station"
                icon={Icon.Rewind}
                shortcut={{ modifiers: ["cmd"], key: "arrowLeft" }}
                onAction={() => runAction("radioatlas://previous", "Previous station")}
              />
              <Action.CopyToClipboard
                title="Copy Stream URL"
                content={station.url}
                shortcut={{ modifiers: ["cmd"], key: "c" }}
              />
              <Action
                title="Open Radio Atlas Globe"
                icon={Icon.Window}
                shortcut={{ modifiers: ["cmd"], key: "o" }}
                onAction={() => runAction("radioatlas://open", "Opened Radio Atlas", false)}
              />
              <Action
                title="Refresh Saved Stations"
                icon={Icon.ArrowClockwise}
                shortcut={{ modifiers: ["cmd", "shift"], key: "r" }}
                onAction={reload}
              />
            </ActionPanel.Section>
          </ActionPanel>
        }
      />
    );
  }

  const showFavorites = filter === "all" || filter === "favorites";
  const showRecent = filter === "all" || filter === "recent";
  const hasAny = favorites.length > 0 || recent.length > 0;

  return (
    <List
      searchBarPlaceholder="Search liked or recent stations by name, country, or genre..."
      searchBarAccessory={
        <List.Dropdown
          tooltip="Filter stations"
          value={filter}
          onChange={(val) => {
            if (val === "all" || val === "favorites" || val === "recent") {
              setFilter(val);
            }
          }}
        >
          <List.Dropdown.Item title="All Saved Stations" value="all" />
          <List.Dropdown.Item title="Liked (Favorites)" value="favorites" />
          <List.Dropdown.Item title="Recent History" value="recent" />
        </List.Dropdown>
      }
    >
      {nowPlaying?.station && (nowPlaying.status === "playing" || nowPlaying.status === "paused" || nowPlaying.status === "loading") ? (
        <List.Section title="Now Playing">
          <List.Item
            title={nowPlaying.station.name}
            subtitle={formatTrackLine(nowPlaying) || formatStationSubtitle(nowPlaying.station)}
            icon={{ source: Icon.Waveform, tintColor: Color.Purple }}
            accessories={[
              ...(nowPlaying.isAirPlay
                ? [{ tag: { value: `AirPlay · ${nowPlaying.outputName}`, color: Color.Blue } }]
                : []),
              { tag: { value: nowPlaying.status === "paused" ? "Paused" : "Live", color: nowPlaying.status === "paused" ? Color.SecondaryText : Color.Purple } },
            ]}
            actions={
              <ActionPanel>
                <Action
                  title={nowPlaying.status === "paused" ? "Resume Playback" : "Pause Playback"}
                  icon={nowPlaying.status === "paused" ? Icon.Play : Icon.Pause}
                  onAction={() => runAction("radioatlas://toggle", nowPlaying.status === "paused" ? "Resumed playback" : "Paused playback")}
                />
                <Action
                  title="Stop Playback"
                  icon={Icon.Stop}
                  shortcut={{ modifiers: ["cmd"], key: "." }}
                  onAction={() => runAction("radioatlas://stop", "Stopped Radio Atlas")}
                />
                <Action
                  title="Next Station"
                  icon={Icon.Forward}
                  onAction={() => runAction("radioatlas://next", "Next station")}
                />
                <Action
                  title="Tune Random Station"
                  icon={Icon.Shuffle}
                  onAction={() => runAction("radioatlas://random", "Tuning random station")}
                />
                <Action
                  title="Open Radio Atlas Globe"
                  icon={Icon.Globe}
                  onAction={() => runAction("radioatlas://open", "Opened Radio Atlas", false)}
                />
              </ActionPanel>
            }
          />
        </List.Section>
      ) : null}

      {!hasAny ? (
        <List.EmptyView
          icon={Icon.Globe}
          title="No Saved Stations Yet"
          description={errorMessage ?? "Favorite or listen to stations in Radio Atlas to search them here."}
          actions={
            <ActionPanel>
              <Action
                title="Open Radio Atlas"
                icon={Icon.Globe}
                onAction={() => runAction("radioatlas://open", "Opened Radio Atlas", false)}
              />
              <Action
                title="Tune Random Station"
                icon={Icon.Shuffle}
                onAction={() => runAction("radioatlas://random", "Tuning random station")}
              />
            </ActionPanel>
          }
        />
      ) : (
        <>
          {showFavorites && favorites.length > 0 ? (
            <List.Section title="Liked Stations" subtitle={`${favorites.length}`}>
              {favorites.map((station) => renderStationItem(station, "fav"))}
            </List.Section>
          ) : null}

          {showRecent && recentOnly.length > 0 ? (
            <List.Section title="Recent Stations" subtitle={`${recentOnly.length}`}>
              {recentOnly.map((station) => renderStationItem(station, "recent"))}
            </List.Section>
          ) : null}
        </>
      )}
    </List>
  );
}
