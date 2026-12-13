import { Toast, showHUD, showToast } from "@raycast/api";
import { sendRadioAtlasURL } from "./radioAtlas";

export default async function NextStationCommand() {
  try {
    await sendRadioAtlasURL("radioatlas://next", { background: true });
    await showHUD("Next station in Radio Atlas");
  } catch (error) {
    await showToast({
      style: Toast.Style.Failure,
      title: "Could not skip station",
      message: error instanceof Error ? error.message : "Install RadioAtlas.app first.",
    });
  }
}
