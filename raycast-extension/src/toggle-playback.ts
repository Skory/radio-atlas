import { Toast, showHUD, showToast } from "@raycast/api";
import { loadNowPlaying, sendRadioAtlasURL } from "./radioAtlas";

export default async function TogglePlaybackCommand() {
  try {
    const before = loadNowPlaying();
    await sendRadioAtlasURL("radioatlas://toggle", { background: true });
    const message =
      before?.status === "playing"
        ? "Paused Radio Atlas"
        : before?.station
          ? `Playing ${before.station.name}`
          : "Resumed Radio Atlas";
    await showHUD(message);
  } catch (error) {
    await showToast({
      style: Toast.Style.Failure,
      title: "Could not toggle Radio Atlas",
      message: error instanceof Error ? error.message : "Install RadioAtlas.app first.",
    });
  }
}
