// The storybook's script (development only): the app's LiveView hooks, which phoenix_storybook
// hands to its LiveSocket.
import { createLiveToastHook } from "live_toast";
import { Hooks } from "./hooks";
import { hooks as colocatedHooks } from "phoenix-colocated/firmowid";

window.storybook = {
  Hooks: { LiveToast: createLiveToastHook(), ...Hooks, ...colocatedHooks },
};
