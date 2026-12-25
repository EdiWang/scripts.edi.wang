const $ = selector => document.querySelector(selector);
const query = $("#query");
const list = $("#scripts");
const numeric = $("#editor input");
const themes = ["System", "Dark", "Light"];
const systemDark = matchMedia("(prefers-color-scheme: dark)");
const tablet = matchMedia("(max-width: 950px)");
const state = { favorites: [], recent: [], theme: "System" };
let scripts = [], categories = [], results = [];
let platform = "All", collection = "", current, usage, cursor;
let feedbackTimer;
const expanded = new Set();

function element(tag, text) {
    const node = document.createElement(tag);
    if (text != null) node.textContent = text;
    return node;
}

function icon(name) {
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    const use = document.createElementNS(svg.namespaceURI, "use");
    use.setAttribute("href", "#" + name);
    svg.setAttribute("viewBox", "0 0 24 24");
    svg.setAttribute("aria-hidden", "true");
    svg.append(use);
    return svg;
}

function button(label, active, action) {
    const node = element("button", label);
    node.setAttribute("aria-pressed", active);
    node.onclick = action;
    return node;
}

function save() {
    try {
        localStorage.setItem("script-center", JSON.stringify(state));
    } catch { /* Preferences remain available for this visit. */ }
}

function applyTheme() {
    const dark = state.theme === "Dark" || (state.theme === "System" && systemDark.matches);
    document.documentElement.classList.toggle("dark", dark);
    $("#theme use").setAttribute("href", dark ? "#moon" : "#sun");
    const next = themes[(themes.indexOf(state.theme) + 1) % themes.length];
    $("#theme").title = `Theme: ${state.theme}. Switch to ${next}`;
    $("#theme").setAttribute("aria-label", $("#theme").title);
}

function filter() {
    const words = query.value.trim().toLowerCase().split(/\s+/);
    results = scripts.filter(s => (platform === "All" || s.platform === platform)
        && (!collection || state[collection].includes(s.name))
        && words.every(word => s.search.includes(word)));
    if (collection === "recent") {
        results.sort((a,b) => state.recent.indexOf(a.name) - state.recent.indexOf(b.name));
    }
    cursor = null;
    const selected = results.includes(current) ? current : results[0];
    if (selected) expanded.add(selected.category);
    drawList();
    if (!selected || selected !== current) select(selected);
    else markSelection();
    updateUrl();
}

function drawList() {
    list.replaceChildren();
    for (const b of $("#collections").children) {
        b.setAttribute("aria-pressed", b.dataset.list === collection);
    }
    $("#list-title").textContent = collection === "recent" ? "Recently copied" :
        collection ? "Favorites" : query.value.trim() ? "Search results" : "Browse by task";
    $("#count").textContent = results.length + (results.length === 1 ? " script" : " scripts");
    const flat = collection || query.value.trim();
    for (const category of flat ? [""] : categories) {
        const items = flat ? results : results.filter(s => s.category === category);
        if (!items.length) continue;
        const group = element("div");
        if (!flat) {
            const toggle = element("button", category);
            toggle.prepend(icon("chevron"));
            toggle.className = "category";
            toggle.setAttribute("aria-expanded", expanded.has(category));
            group.hidden = !expanded.has(category);
            toggle.onclick = () => {
                group.hidden = !group.hidden;
                toggle.setAttribute("aria-expanded", !group.hidden);
                if (group.hidden) expanded.delete(category);
                else expanded.add(category);
            };
            list.append(toggle);
        }
        for (const s of items) {
            const row = element("button");
            row.className = "script";
            row.dataset.name = s.name;
            const label = element("span", s.title);
            label.append(element("code", s.name));
            row.append(icon(s.icon || "terminal"), label);
            row.onclick = () => {
                select(s);
                updateUrl(true);
                if (tablet.matches) $("#detail").focus({preventScroll: true});
            };
            group.append(row);
        }
        list.append(group);
    }
    markSelection();
}

function markSelection() {
    for (const row of list.querySelectorAll(".script")) {
        row.setAttribute("aria-current", row.dataset.name === current?.name);
        row.classList.toggle("cursor", row === cursor);
    }
}

function select(script, index, value) {
    current = script;
    cursor = null;
    markSelection();
    $("article").hidden = !script;
    $("#status").hidden = !!script;
    if (!script) {
        $("#status").textContent = collection && !state[collection].length
            ? (collection === "favorites" ? "Star a script to add it to Favorites." : "Copied scripts will appear here.")
            : "No matching scripts. Try another search or platform.";
        return;
    }
    $("#detail").scrollTop = 0;
    $("h1").textContent = script.title;
    $("#filename").textContent = script.name;
    $("#view").href = "https://github.com/EdiWang/scripts.edi.wang/blob/master/src/" + encodeURIComponent(script.path);
    $("#favorite").setAttribute("aria-pressed", state.favorites.includes(script.name));
    $("#meta").textContent = [script.platform, script.shell].join(" · ");
    if (script.requiresAdmin) $("#meta").append(element("strong", " · Administrator required"));
    $("#description").textContent = script.description;
    $("#notice").hidden = !script.notice;
    $("#notice span").textContent = script.notice || "";
    $("#notice").classList.toggle("warning", script.noticeType !== "info");
    $("#parameters").hidden = !script.parameters.length;
    $("tbody").replaceChildren();
    $("th:nth-child(2)").hidden = !script.defaults;
    for (const parameter of script.parameters) {
        const [name, ...description] = parameter.split(":");
        const row = element("tr");
        const prefix = script.shell.includes("PowerShell") && !name.startsWith("-") ? "-" : "";
        row.append(element("td", prefix + name));
        if (script.defaults) row.append(element("td", script.defaults[name] ?? "—"));
        row.append(element("td", description.join(":").trim()));
        $("tbody").append(row);
    }
    $("#requirements").hidden = !script.requirements.length;
    $("ul").replaceChildren(...script.requirements.map(item => element("li", item)));
    const chosen = script.usage[index] || script.usage.find(u => u.preferred) || script.usage[0];
    $("#usage").replaceChildren(...script.usage.map(u => button(u.title, u === chosen, () => {
        showUsage(u);
        updateUrl(true);
    })));
    showUsage(chosen, value);
}

function fieldPrefix(field) {
    return field.flag === ":" ? ":" : field.flag + " ";
}

function showUsage(example, value) {
    if (value == null && current.usage.includes(usage) && example.input && usage.input?.label === example.input.label) {
        value = numeric.value;
    }
    usage = example;
    $("#feedback").textContent = "";
    Array.from($("#usage").children).forEach((b,i) => b.setAttribute("aria-pressed", current.usage[i] === usage));
    const field = usage.input;
    $("#editor").hidden = !field;
    if (field) {
        $("#editor span").textContent = field.label;
        numeric.min = field.min;
        numeric.max = field.max ?? 2147483647;
        numeric.value = value ?? usage.command.split(fieldPrefix(field))[1].match(/^\d+/)[0];
        const fallback = current.defaults?.[field.flag.replace(/^-+/, "")];
        $("#unit").textContent = field.unit || "";
        $("#editor small").textContent = fallback != null ? "Default: " + fallback + " " + (field.unit || "") : "";
    }
    preview();
}

function preview() {
    let command = usage.command;
    const field = usage.input;
    const invalid = field && (!numeric.validity.valid || !/^\d+$/.test(numeric.value));
    $("#copy").disabled = $("#share").disabled = !!invalid;
    $("#feedback").textContent = "";
    const output = $("#command");
    if (invalid) {
        output.textContent = `Enter a whole number from ${numeric.min} to ${numeric.max}.`;
        return;
    }
    if (field) {
        const prefix = fieldPrefix(field);
        const start = command.indexOf(prefix) + prefix.length;
        command = command.slice(0,start) + command.slice(start).replace(/^\d+/, String(numeric.valueAsNumber));
    }
    output.replaceChildren();
    for (const token of command.split(/(https?:\/\/[^\s)"']+|--?[A-Za-z][\w-]*|\b\d+\b|\b(?:iex|irm|curl|bash|sudo)\b)/g)) {
        const part = element("span", token);
        part.className = token.startsWith("https:") ? "url" : /^[-0-9]/.test(token) ? "arg" : "literal";
        output.append(part);
    }
}

async function copy(text, message, script) {
    const original = usage;
    try {
        await navigator.clipboard.writeText(text);
        if (script) {
            state.recent = [script.name, ...state.recent.filter(n => n !== script.name)];
            save();
            if (collection === "recent") filter();
        }
    } catch {
        message = script ? "Copy failed. Select the command to copy it." : "Copy failed.";
    }
    if (original !== usage) return;
    $("#feedback").textContent = message;
    clearTimeout(feedbackTimer);
    feedbackTimer = setTimeout(() => $("#feedback").textContent = "", 2200);
}

// Only explicit selections add history entries. Typing replaces the current URL.
function updateUrl(push = false) {
    const url = new URL(location.href);
    url.hash = current ? new URLSearchParams({
        script: current.name,
        usage: current.usage.indexOf(usage),
        ...(usage.input && !$("#share").disabled ? { value: numeric.value } : {})
    }) : "";
    if (url.href === location.href) return;
    if (push) history.pushState(null, "", url);
    else history.replaceState(null, "", url);
}

function openLink() {
    const params = new URLSearchParams(location.hash.slice(1));
    const script = scripts.find(s => s.name === params.get("script")) || scripts[0];
    query.value = collection = "";
    platform = "All";
    updatePlatforms();
    if (!script) return filter();
    results = scripts;
    expanded.add(script.category);
    drawList();
    usage = null;
    const index = params.has("usage") ? Number(params.get("usage")) : undefined;
    select(script, index, params.get("value"));
    if (location.hash) updateUrl();
    list.querySelector('[aria-current="true"]').scrollIntoView({block:"nearest"});
}

function updatePlatforms() {
    for (const b of $("#platforms").children) b.setAttribute("aria-pressed", b.dataset.platform === platform);
}

function keyboard(event) {
    if (event.ctrlKey || event.altKey || event.metaKey) return;
    const key = event.key;
    if (key === "/" && !event.target.matches("input")) {
        event.preventDefault();
        query.focus();
    } else if (key === "Escape") {
        query.value = "";
        filter();
        query.focus();
    } else if (event.target === query || event.target.closest("#scripts")) {
        if (key === "Enter" && event.target === query) {
            (cursor || list.querySelector('[aria-current="true"]'))?.click();
        } else if (key === "ArrowDown" || key === "ArrowUp") {
            const rows = [...list.querySelectorAll("div:not([hidden]) .script")];
            if (!rows.length) return;
            event.preventDefault();
            const pos = rows.indexOf(cursor || (event.target === query ? list.querySelector('[aria-current="true"]') : event.target));
            cursor = rows[pos < 0 && key === "ArrowUp" ? rows.length-1 :
                (pos + (key === "ArrowDown" ? 1 : -1) + rows.length) % rows.length];
            cursor.scrollIntoView({block:"nearest"});
            if (event.target !== query) cursor.focus();
            markSelection();
        }
    }
}

async function init() {
    document.querySelectorAll("svg:not([hidden])").forEach(svg => svg.setAttribute("viewBox","0 0 24 24"));
    try {
        const stored = JSON.parse(localStorage.getItem("script-center"));
        if (themes.includes(stored?.theme)) state.theme = stored.theme;
        for (const key of ["favorites","recent"]) if (Array.isArray(stored?.[key])) state[key] = stored[key];
    } catch { /* Storage is optional. */ }
    applyTheme();
    systemDark.onchange = applyTheme;
    $("#theme").onclick = () => {
        state.theme = themes[(themes.indexOf(state.theme) + 1) % themes.length];
        applyTheme();
        save();
    };
    const response = await fetch("scripts.json");
    if (!response.ok) throw new Error(response.statusText);
    const data = await response.json();
    categories = data.categories;
    categories.slice(0,2).forEach(category => expanded.add(category));
    scripts = data.scripts;
    for (const s of scripts) {
        s.title ||= s.name;
        s.parameters ??= [];
        s.requirements ??= [];
        s.category ||= "Other";
        if (!categories.includes(s.category)) categories.push(s.category);
        s.search = [s.title,s.name,s.description,s.platform,s.shell,s.category,...s.parameters,...s.requirements,
            ...s.usage.map(u => u.title)].join(" ").toLowerCase();
    }
    scripts.sort((a,b) => categories.indexOf(a.category) - categories.indexOf(b.category)
        || (a.order ?? Infinity) - (b.order ?? Infinity) || a.title.localeCompare(b.title));
    for (const name of ["All", ...new Set(scripts.map(s => s.platform))]) {
        const count = scripts.filter(s => name === "All" || s.platform === name).length;
        const b = button(name + " " + count, platform === name, () => {
            platform = name;
            updatePlatforms();
            filter();
        });
        b.dataset.platform = name;
        $("#platforms").append(b);
    }
    for (const b of $("#collections").children) b.onclick = () => {
        collection = collection === b.dataset.list ? "" : b.dataset.list;
        filter();
    };
    $("#favorite").onclick = () => {
        const name = current.name;
        state.favorites = state.favorites.includes(name) ? state.favorites.filter(n => n !== name) : [...state.favorites,name];
        save();
        $("#favorite").setAttribute("aria-pressed", state.favorites.includes(name));
        if (collection === "favorites") filter();
    };
    $("#copy").onclick = () => copy($("#command").textContent, "Copied", current);
    $("#share").onclick = () => {
        updateUrl();
        copy(location.href, "Link copied");
    };
    numeric.oninput = () => {
        preview();
        updateUrl();
    };
    query.oninput = filter;
    document.addEventListener("keydown", keyboard);
    window.onhashchange = openLink;
    openLink();
}

init().catch(error => {
    console.error(error);
    $("#status").hidden = false;
    $("#status").textContent = "Could not load scripts. Refresh the page to retry.";
});
