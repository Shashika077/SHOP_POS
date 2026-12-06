(function () {
  function apply(lang) {
    lang = lang === "en" ? "en" : "si";
    try { localStorage.setItem("cools_lang", lang); } catch (_) {}
    document.documentElement.lang = lang;
    document.querySelectorAll("[data-si][data-en]").forEach(function (el) {
      if (el.tagName === "INPUT" || el.tagName === "TEXTAREA") return;
      // Never wipe containers that hold icons/inputs/children.
      if (el.children && el.children.length > 0) return;
      var text = el.getAttribute(lang === "en" ? "data-en" : "data-si");
      if (el.tagName === "OPTION") {
        el.textContent = text;
        return;
      }
      el.textContent = text;
    });
    document.querySelectorAll("[data-lang]").forEach(function (button) {
      button.setAttribute("aria-pressed", String(button.getAttribute("data-lang") === lang));
    });
  }
  window.setLang = apply;
  var initial = "si";
  try { initial = localStorage.getItem("cools_lang") || "si"; } catch (_) {}
  apply(initial);
})();
