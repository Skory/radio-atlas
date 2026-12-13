import { Toast, showHUD, showToast } from "@raycast/api";
import { sendRadioAtlasURL } from "./radioAtlas";

export default async function TuneRandomCommand() {
  try {
    await sendRadioAtlasURL("radioatlas://random", { background: true });
    await showHUD("Tuning random station in Radio Atlas");
  } catch (error) {
    await showToast({
      style: Toast.Style.Failure,
      title: "Could not tune random station",
      message: error instanceof Error ? error.message : "Install RadioAtlas.app first.",
    });
  }
}
