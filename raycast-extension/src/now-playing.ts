import { Clipboard, showHUD } from "@raycast/api";
import { formatTrackCopy, formatTrackLine, loadNowPlaying } from "./radioAtlas";

export default async function NowPlayingCommand() {
  const snapshot = loadNowPlaying();
  if (!snapshot?.station || snapshot.status === "idle" || snapshot.status === "stopped") {
    await showHUD("Radio Atlas: Nothing playing");
    return;
  }

  const trackLine = formatTrackLine(snapshot);
  const copyText = formatTrackCopy(snapshot);
  if (copyText) {
    await Clipboard.copy(copyText);
  }

  const routeSuffix = snapshot.isAirPlay && snapshot.outputName ? ` · AirPlay (${snapshot.outputName})` : "";
  const label = trackLine
    ? `${snapshot.station.name} — ${trackLine}${routeSuffix}${copyText ? " (Copied)" : ""}`
    : `${snapshot.station.name}${routeSuffix}`;
  await showHUD(label);
}
