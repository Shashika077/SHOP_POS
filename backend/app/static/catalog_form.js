(function () {
  const PREVIEW = 9;
  const grid = document.getElementById("icon-grid");
  const search = document.getElementById("icon-search");
  const showAllBtn = document.getElementById("icon-show-all");
  const empty = document.getElementById("icon-empty");
  const photoInput = document.getElementById("photo-input");
  const photoPreview = document.getElementById("photo-preview");
  const photoName = document.getElementById("photo-name");
  const form = document.getElementById("catalog-form");
  if (!grid || !search) return;

  let showAll = false;
  const choices = Array.from(grid.querySelectorAll(".icon-choice"));

  function applyFilter() {
    const q = (search.value || "").trim().toLowerCase();
    let visible = 0;
    choices.forEach((el) => {
      const idx = Number(el.dataset.index || 0);
      const en = el.dataset.searchEn || "";
      const si = el.dataset.searchSi || "";
      const key = el.dataset.key || "";
      const radio = el.querySelector('input[type="radio"]');
      const selected = radio && radio.checked;
      const match =
        !q || en.includes(q) || si.toLowerCase().includes(q) || key.includes(q);
      const inPreview = showAll || !!q || selected || idx < PREVIEW;
      const show = match && inPreview;
      el.hidden = !show;
      if (show) visible += 1;
    });
    if (empty) empty.hidden = visible > 0;
    if (showAllBtn) showAllBtn.hidden = !!q || showAll;
  }

  search.addEventListener("input", applyFilter);
  if (showAllBtn) {
    showAllBtn.addEventListener("click", () => {
      showAll = true;
      applyFilter();
    });
  }

  choices.forEach((el) => {
    el.addEventListener("click", () => {
      const radio = el.querySelector('input[type="radio"]');
      if (!radio) return;
      radio.checked = true;
      if (photoInput) photoInput.value = "";
      if (photoName) {
        photoName.textContent = photoName.getAttribute("data-en") || "No file chosen";
      }
      if (photoPreview) {
        photoPreview.innerHTML = "";
        photoPreview.classList.add("hidden");
      }
      const keep = form && form.querySelector("#keep-photo");
      if (keep) keep.checked = false;
      applyFilter();
    });
  });

  applyFilter();

  if (photoInput) {
    photoInput.addEventListener("change", () => {
      const file = photoInput.files && photoInput.files[0];
      if (photoName) {
        photoName.textContent = file
          ? file.name
          : photoName.getAttribute("data-en") || "No file chosen";
      }
      if (photoPreview) {
        photoPreview.innerHTML = "";
        photoPreview.classList.add("hidden");
      }
      if (!file) return;
      if (photoPreview) {
        const url = URL.createObjectURL(file);
        const img = document.createElement("img");
        img.src = url;
        img.alt = "Preview";
        photoPreview.appendChild(img);
        photoPreview.classList.remove("hidden");
      }
      choices.forEach((el) => {
        const radio = el.querySelector('input[type="radio"]');
        if (radio) radio.checked = false;
      });
      const keep = form && form.querySelector("#keep-photo");
      if (keep) keep.checked = false;
    });
  }

  if (form) {
    form.addEventListener("submit", (e) => {
      const hasPhoto =
        (photoInput && photoInput.files && photoInput.files.length > 0) ||
        !!(form.querySelector("#keep-photo:checked"));
      const hasIcon = !!form.querySelector('input[name="image_key"]:checked');
      if (!hasPhoto && !hasIcon) {
        e.preventDefault();
        alert("Choose an icon or upload a photo.\nඅයිකනයක් හෝ ඡායාරූපයක් තෝරන්න.");
        search.focus();
      }
    });
  }
})();
