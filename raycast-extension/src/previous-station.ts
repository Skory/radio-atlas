import { Toast, showHUD, showToast } from "@raycast/api";
import { sendRadioAtlasURL } from "./radioAtlas";

export default async function PreviousStationCommand() {
  try {
    await sendRadioAtlasURL("radioatlas://previous", { background: true });
    await showHUD("Previous station in Radio Atlas");
  } catch (error) {
    await showToast({
      style: Toast.Style.Failure,
      title: "Could not go to previous station",
      message: error instanceof Error ? error.message : "Install RadioAtlas.app first.",
    });
  }
}
