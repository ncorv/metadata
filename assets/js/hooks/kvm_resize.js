/**
 * KvmResize — LiveView hook that auto-sizes a same-origin iframe to its
 * content and focuses it so keyboard events reach the KVM applet.
 *
 * The iframe must be wrapped in a container with `phx-update="ignore"` so
 * LiveView never patches it after the initial render — otherwise LiveView
 * would destroy the iframe and kill the active VNC/WebSocket session inside.
 */
const KvmResizeHook = {
  mounted() {
    this._iframe = this.el.querySelector("iframe");
    if (this._iframe) {
      this._iframe.addEventListener("load", () => {
        this._observe();
        this._focusIframe();
      });
    }
  },

  _observe() {
    try {
      const doc = this._iframe.contentDocument;
      if (!doc) return;

      this._adjust(doc);

      this._ro = new ResizeObserver(() => this._adjust(doc));
      this._ro.observe(doc.documentElement);
      if (doc.body) this._ro.observe(doc.body);
    } catch (_e) {
      // Cross-origin or not ready
    }
  },

  _adjust(doc) {
    const h = doc.documentElement.scrollHeight;
    if (h > 0) {
      this._iframe.style.height = h + "px";
    }
  },

  /** Focus the iframe so the browser routes keyboard events into it. */
  _focusIframe() {
    const iframe = this._iframe;

    const doFocus = () => {
      iframe.focus();
      try {
        const doc = iframe.contentDocument;
        if (!doc) return;
        const canvas = doc.getElementById("noVNC_canvas");
        if (canvas) {
          canvas.setAttribute("tabindex", "0");
          canvas.focus();
        }
        // Activate ATEN keyboard/mouse handlers if available
        if (doc.defaultView && doc.defaultView.UI) {
          try { doc.defaultView.UI.displayFocus(); } catch (_e) {}
        }
      } catch (_e) {}
    };

    // Initial focus
    doFocus();

    // Refocus on click
    this.el.addEventListener("click", doFocus);

    // Auto-focus on mouseover so keystrokes work without clicking
    this.el.addEventListener("mouseover", doFocus);
  },

  destroyed() {
    if (this._ro) this._ro.disconnect();
  },
};

export default KvmResizeHook;
