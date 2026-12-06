(() => {
  const input = document.getElementById("barcode-input");
  const openBtn = document.getElementById("barcode-scan-btn");
  const dialog = document.getElementById("barcode-scan-dialog");
  const video = document.getElementById("barcode-video");
  const statusEl = document.getElementById("barcode-scan-status");
  const closeBtn = document.getElementById("barcode-scan-close");
  if (!input || !openBtn || !dialog || !video || !statusEl || !closeBtn) return;

  let stream = null;
  let detector = null;
  let raf = 0;
  let done = false;

  function setStatus(si, en) {
    statusEl.setAttribute("data-si", si);
    statusEl.setAttribute("data-en", en);
    const lang = document.documentElement.lang === "en" ? "en" : "si";
    statusEl.textContent = lang === "en" ? en : si;
  }

  async function stop() {
    done = true;
    if (raf) cancelAnimationFrame(raf);
    raf = 0;
    if (stream) {
      stream.getTracks().forEach((t) => t.stop());
      stream = null;
    }
    video.srcObject = null;
    if (dialog.open) dialog.close();
  }

  async function tick() {
    if (done || !detector || video.readyState < 2) {
      if (!done) raf = requestAnimationFrame(tick);
      return;
    }
    try {
      const codes = await detector.detect(video);
      if (codes && codes.length) {
        const raw = (codes[0].rawValue || "").trim();
        if (raw) {
          input.value = raw;
          input.dispatchEvent(new Event("input", { bubbles: true }));
          await stop();
          return;
        }
      }
    } catch (_) {
      /* keep scanning */
    }
    if (!done) raf = requestAnimationFrame(tick);
  }

  async function start() {
    done = false;
    if (!("BarcodeDetector" in window)) {
      setStatus(
        "මෙම බ්‍රවුසරයේ webcam ස්කෑන් සහාය නැත — කේතය ටයිප් කරන්න.",
        "This browser cannot scan with webcam — type the code instead."
      );
      dialog.showModal();
      return;
    }
    try {
      detector = new BarcodeDetector({
        formats: [
          "qr_code",
          "ean_13",
          "ean_8",
          "code_128",
          "code_39",
          "upc_a",
          "upc_e",
          "itf",
        ],
      });
    } catch (_) {
      detector = new BarcodeDetector();
    }
    setStatus(
      "කැමරාව විවෘත වෙමින්…",
      "Opening camera…"
    );
    dialog.showModal();
    try {
      stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: "environment" },
        audio: false,
      });
      video.srcObject = stream;
      await video.play();
      setStatus(
        "බාර්කෝඩ් හෝ QR කේතය webcam ඉදිරියේ තබන්න",
        "Hold the barcode or QR in front of the webcam"
      );
      raf = requestAnimationFrame(tick);
    } catch (_) {
      setStatus(
        "කැමරාව විවෘත කළ නොහැක — අවසර දෙන්න හෝ කේතය ටයිප් කරන්න.",
        "Could not open camera — allow access or type the code."
      );
    }
  }

  openBtn.addEventListener("click", start);
  closeBtn.addEventListener("click", stop);
  dialog.addEventListener("close", stop);
})();
