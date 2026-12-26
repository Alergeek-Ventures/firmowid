// The storybook's script (development only): the app's LiveView hooks, which phoenix_storybook
// hands to its LiveSocket.
import { Hooks } from "./hooks";
import { LiveToast } from "./hooks/live_toast";
import { hooks as colocatedHooks } from "phoenix-colocated/firmowid";

window.storybook = {
  Hooks: { LiveToast, ...Hooks, ...colocatedHooks },
};
