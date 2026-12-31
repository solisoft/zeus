(function () {
  let shortcut, cached;
  // Soli replaces the body on navigation. Keep the index, but bind controls
  // to the current page and dispose of the previous keyboard shortcut.
  function bindSearch() {
    const button = document.querySelector(".open-search");
    const dialog = document.querySelector(".doc-search");
    if (!button || !dialog || !button.hidden) return;
    shortcut?.abort();
    const controller = new AbortController();
    shortcut = controller;
    const input = dialog.querySelector("input");
    const list = dialog.querySelector("ol");
    const status = dialog.querySelector("p");
    const words = text => (text.toLowerCase().match(/[a-z0-9_]+/g) || []).join(" ");
    let index;

    async function load() {
      const wasm = import(dialog.dataset.module).catch(() => null);
      const response = await fetch("/search-index");
      if (!response.ok) throw new Error(response.status);
      const rows = (await response.json()).map(([page, title, url, text]) => ({
        page, title, url, heading: words(title), terms: words(page + " " + title + " " + text)
      }));
      return { rows, corpus: rows.map(row => row.terms).join("\n"), rank: (await wasm)?.search };
    }

    function show() {
      if (!index) return;
      const query = words(input.value);
      const terms = [...new Set(query.split(" "))];
      let scores;
      if (query && index.rank) scores = index.rank(index.corpus, terms.join(" "));
      const results = [];
      index.rows.forEach((row, i) => {
        if (!query && row.url.includes("#")) return;
        if (!terms.every(term => row.terms.includes(term))) return;
        const title = row.heading;
        const boost = title === query ? 100 : title.startsWith(query + " ") ? 70 :
          title.endsWith(" " + query) ? 60 : title.includes(query) ? 40 : 0;
        results.push({ row, score: boost + (scores?.[i] || 0) });
      });
      if (query) results.sort((a, b) => b.score - a.score);
      status.textContent = !query ? "All pages" : results.length ?
        "Top matches · ↑ ↓ to move, Enter to open" : "No results. Try a type, method or error code.";
      list.replaceChildren();
      for (const { row } of results.slice(0, query ? 18 : results.length)) {
        const item = document.createElement("li");
        const link = document.createElement("a");
        link.href = row.url;
        link.textContent = row.title;
        if (row.title !== row.page) {
          const group = document.createElement("small");
          group.textContent = row.page;
          link.append(group);
        }
        item.append(link);
        list.append(item);
      }
      list.scrollTop = 0;
    }

    async function open() {
      if (!dialog.open) dialog.showModal();
      input.focus();
      input.select();
      status.textContent = "Loading documentation…";
      try {
        index = await (cached ??= load());
        show();
      } catch {
        cached = null;
        status.textContent = "Could not load search. Close and reopen to retry.";
      }
    }

    button.hidden = false;
    if (/Mac|iPhone|iPad/.test(navigator.platform)) button.querySelector("kbd").textContent = "⌘ K";
    button.addEventListener("click", open);
    document.addEventListener("keydown", event => {
      if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "k") {
        event.preventDefault();
        open();
      }
    }, { signal: controller.signal });
    input.addEventListener("input", show);
    dialog.addEventListener("keydown", event => {
      const links = [...list.querySelectorAll("a")];
      if (event.key === "Enter" && event.target === input) {
        event.preventDefault();
        links[0]?.click();
      }
      if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
      event.preventDefault();
      const next = links.indexOf(event.target) + (event.key === "ArrowDown" ? 1 : -1);
      (links[next] || input).focus();
    });
    list.addEventListener("click", () => dialog.close());

    // Link to subsections from the active page without expanding the whole menu.
    const menu = document.querySelector('.pages a[aria-current="page"] + ul');
    if (menu && !document.body.classList.contains("api") && !menu.querySelector("ul")) {
      let parent;
      for (const heading of document.querySelectorAll("main > h2, main > h3")) {
        if (heading.tagName === "H2") {
          parent = [...menu.children].find(li => li.firstElementChild.hash === "#" + heading.id);
        } else if (parent && heading.id) {
          if (!parent.querySelector("ul")) parent.append(document.createElement("ul"));
          const item = document.createElement("li");
          item.append(heading.querySelector("a").cloneNode(true));
          parent.lastElementChild.append(item);
        }
      }
    }
  }

  function filterLibrary() {
    const main = document.querySelector(".api main");
    if (!main || main.querySelector(".api-filter")) return;
    const filter = document.createElement("label");
    filter.className = "api-filter";
    const input = document.createElement("input");
    input.type = "search";
    input.placeholder = "Filter by name or signature, e.g. String.split";
    input.setAttribute("aria-label", "Filter the standard library");
    const count = document.createElement("output");
    filter.append(input, count);
    main.querySelector("h2").before(filter);
    const groups = [];
    for (const element of main.querySelectorAll(":scope > h2, :scope > h3")) {
      if (element.tagName === "H2") {
        groups.push({ title: element, entries: [] });
        continue;
      }
      const parts = [element];
      for (let next = element.nextElementSibling; next?.tagName === "P"; next = next.nextElementSibling) parts.push(next);
      groups.at(-1).entries.push({ parts, text: parts.map(p => p.textContent).join(" ").toLowerCase() });
    }
    function apply() {
      const query = input.value.toLowerCase().trim();
      let matches = 0;
      for (const {title, entries} of groups) {
        const before = matches;
        for (const {parts, text} of entries) {
          const show = text.includes(query) || title.textContent.toLowerCase().includes(query);
          if (show) matches++;
          for (const part of parts) part.hidden = !show;
        }
        title.hidden = before === matches;
      }
      count.textContent = matches === 1 ? "1 entry" : matches + " entries";
    }
    input.addEventListener("input", apply);
    // Reveal filtered entries before following a deep link.
    document.body.addEventListener("click", event => {
      if (input.value && event.target.closest("a[href*='#']")) {
        input.value = "";
        apply();
      }
    });
    apply();
  }
  function init() {
    bindSearch();
    filterLibrary();
  }
  document.addEventListener("soli:load", init);
  init();
})();
