import { Toast, showHUD, showToast } from "@raycast/api";
import { sendRadioAtlasURL } from "./radioAtlas";

export default async function StopPlaybackCommand() {
  try {
    await sendRadioAtlasURL("radioatlas://stop", { background: true });
    await showHUD("Stopped Radio Atlas");
  } catch (error) {
    await showToast({
      style: Toast.Style.Failure,
      title: "Could not stop Radio Atlas",
      message: error instanceof Error ? error.message : "Install RadioAtlas.app first.",
    });
  }
}
