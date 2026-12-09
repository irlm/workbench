// Placeholder until the prefix mod is written: opening it closes it again.
import { View, div } from "gpui-kit";
import { closeOverlay, props } from "herdr";
export default class WbPrefix extends View {
  init() { closeOverlay(props().overlay); }
  render() { return div(); }
}
