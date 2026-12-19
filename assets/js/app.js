// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import topbar from "../vendor/topbar"

// Hält den Bildschirm wach (Zweitbildschirm). Ohne Unterstützung – z. B. ohne HTTPS im LAN,
// die Screen Wake Lock API braucht einen sicheren Kontext – wird still nichts getan.
const WakeLock = {
  mounted() {
    this.lock = null
    this.request = async () => {
      if (!("wakeLock" in navigator) || document.visibilityState !== "visible") return
      try {
        this.lock = await navigator.wakeLock.request("screen")
      } catch (_error) {
        this.lock = null
      }
    }
    // Der Browser gibt die Sperre beim Tab-Wechsel frei → beim Zurückkehren erneuern.
    this.onVisibility = () => { if (document.visibilityState === "visible") this.request() }
    document.addEventListener("visibilitychange", this.onVisibility)
    this.request()
  },
  destroyed() {
    document.removeEventListener("visibilitychange", this.onVisibility)
    if (this.lock) this.lock.release().catch(() => {})
    this.lock = null
  }
}

let csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
let liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  hooks: {WakeLock},
  params: {_csrf_token: csrfToken, timezone_offset: -new Date().getTimezoneOffset()}
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

