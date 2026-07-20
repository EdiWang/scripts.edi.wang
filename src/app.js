const DATA_URL = "scripts.json";

const listElement = document.querySelector("#script-list");
const statusElement = document.querySelector("#status");
const searchInput = document.querySelector("#search-input");
const platformFiltersElement = document.querySelector("#platform-filters");
const visibleCountElement = document.querySelector("#visible-count");
const visibleCountLabelElement = document.querySelector(".summary-muted");
const cardTemplate = document.querySelector("#script-card-template");
const usageTemplate = document.querySelector("#usage-template");

let scripts = [];
let activePlatform = "All";

function setStatus(message, type = "info") {
    statusElement.textContent = message;
    statusElement.className = `status is-visible${type === "error" ? " is-error" : ""}`;
}

function clearStatus() {
    statusElement.textContent = "";
    statusElement.className = "status";
}

function createChip(text) {
    const chip = document.createElement("span");
    chip.className = "meta-chip";
    chip.textContent = text;
    return chip;
}

function createDetailRow(label, value) {
    const row = document.createElement("div");
    row.className = "detail-row";

    const labelElement = document.createElement("span");
    labelElement.className = "detail-label";
    labelElement.textContent = label;

    const content = document.createElement("div");
    content.className = "detail-content";

    if (Array.isArray(value)) {
        const list = document.createElement("ul");
        list.className = "detail-list";
        value.forEach((item) => {
            const listItem = document.createElement("li");
            listItem.textContent = item;
            list.appendChild(listItem);
        });
        content.appendChild(list);
    } else {
        const paragraph = document.createElement("p");
        paragraph.className = "detail-text";
        paragraph.textContent = value;
        content.appendChild(paragraph);
    }

    row.append(labelElement, content);
    return row;
}

async function copyText(text, button) {
    const originalLabel = button.textContent;
    const originalAppearance = button.getAttribute("appearance") ?? "subtle";

    try {
        if (navigator.clipboard && window.isSecureContext) {
            await navigator.clipboard.writeText(text);
        } else {
            const textarea = document.createElement("textarea");
            textarea.value = text;
            textarea.setAttribute("readonly", "");
            textarea.style.position = "fixed";
            textarea.style.left = "-9999px";
            document.body.appendChild(textarea);
            textarea.select();
            document.execCommand("copy");
            textarea.remove();
        }

        button.textContent = "Copied";
        button.classList.add("is-copied");
        button.setAttribute("appearance", "primary");
        window.setTimeout(() => {
            button.textContent = originalLabel;
            button.classList.remove("is-copied");
            button.setAttribute("appearance", originalAppearance);
        }, 1400);
    } catch {
        button.textContent = "Failed";
        window.setTimeout(() => {
            button.textContent = originalLabel;
        }, 1400);
    }
}

function renderUsage(usage) {
    const usageNode = usageTemplate.content.cloneNode(true);
    const usageItem = usageNode.querySelector(".usage-item");
    const title = usageNode.querySelector(".usage-title");
    const command = usageNode.querySelector("code");
    const button = usageNode.querySelector(".copy-button");

    title.textContent = usage.title;
    command.textContent = usage.command;
    button.addEventListener("click", () => copyText(usage.command, button));

    return usageItem;
}

function renderPlatformFilters() {
    const platformCounts = scripts.reduce((counts, script) => {
        counts.set(script.platform, (counts.get(script.platform) ?? 0) + 1);
        return counts;
    }, new Map());

    const platforms = ["All", ...Array.from(platformCounts.keys()).sort((a, b) => a.localeCompare(b))];
    platformFiltersElement.replaceChildren();

    platforms.forEach((platform) => {
        const button = document.createElement("fluent-button");
        const count = platform === "All" ? scripts.length : platformCounts.get(platform);

        button.className = "platform-filter";
        button.setAttribute("type", "button");
        button.textContent = `${platform} (${count})`;
        button.setAttribute("appearance", platform === activePlatform ? "primary" : "outline");
        button.classList.toggle("is-active", platform === activePlatform);
        button.addEventListener("click", () => {
            activePlatform = platform;
            renderPlatformFilters();
            filterScripts();
        });

        platformFiltersElement.appendChild(button);
    });
}

function renderScripts(items) {
    listElement.replaceChildren();
    visibleCountElement.textContent = String(items.length);
    visibleCountLabelElement.textContent = items.length === 1 ? "script" : "scripts";

    if (items.length === 0) {
        setStatus("No scripts match your search.");
        return;
    }

    clearStatus();

    const fragment = document.createDocumentFragment();

    items.forEach((script) => {
        const cardNode = cardTemplate.content.cloneNode(true);
        const card = cardNode.querySelector(".script-card");
        const name = cardNode.querySelector(".script-name");
        const meta = cardNode.querySelector(".script-meta");
        const description = cardNode.querySelector(".script-description");
        const detail = cardNode.querySelector(".script-detail");
        const usageList = cardNode.querySelector(".usage-list");

        name.textContent = script.name;
        description.textContent = script.description;

        meta.append(createChip(script.platform), createChip(script.shell));

        if (script.requiresAdmin) {
            const adminChip = createChip("Administrator");
            adminChip.classList.add("is-admin");
            meta.append(adminChip);
        }

        if (script.parameters?.length) {
            detail.append(createDetailRow("Parameters", script.parameters));
        }

        if (script.requirements?.length) {
            detail.append(createDetailRow("Requires", script.requirements));
        }

        script.usage.forEach((usage) => {
            usageList.appendChild(renderUsage(usage));
        });

        fragment.appendChild(card);
    });

    listElement.appendChild(fragment);
}

function getSearchQuery() {
    const control = searchInput.shadowRoot?.querySelector("input");
    return (searchInput.dataset.searchValue ?? searchInput.value ?? control?.value ?? "").trim().toLocaleLowerCase();
}

function filterScripts() {
    const query = getSearchQuery();

    renderScripts(
        scripts.filter((script) => {
            const matchesPlatform = activePlatform === "All" || script.platform === activePlatform;
            const searchableText = `${script.name} ${script.description}`.toLocaleLowerCase();
            return matchesPlatform && searchableText.includes(query);
        })
    );
}

async function loadScripts() {
    try {
        setStatus("Loading scripts...");
        const response = await fetch(DATA_URL, { cache: "no-store" });

        if (!response.ok) {
            throw new Error(`HTTP ${response.status}`);
        }

        const data = await response.json();
        scripts = data.scripts ?? [];
        scripts.sort((a, b) => a.name.localeCompare(b.name));
        renderPlatformFilters();
        renderScripts(scripts);
    } catch (error) {
        visibleCountElement.textContent = "0";
        setStatus(`Unable to load scripts.json. ${error.message}`, "error");
    }
}

function bindSearchInput() {
    const handleHostSearch = (event) => {
        const source = event.composedPath?.()[0];

        if (source === searchInput && typeof searchInput.value === "string") {
            searchInput.dataset.searchValue = searchInput.value;
        }

        filterScripts();
    };

    searchInput.addEventListener("input", handleHostSearch);
    searchInput.addEventListener("change", handleHostSearch);
    searchInput.addEventListener("keyup", handleHostSearch);

    const bindFluentControl = () => {
        const control = searchInput.shadowRoot?.querySelector("input");

        if (!control || control.dataset.searchBound === "true") {
            return;
        }

        control.setAttribute("aria-label", searchInput.getAttribute("aria-label") ?? "Search scripts");
        control.dataset.searchBound = "true";
        const handleControlSearch = () => {
            searchInput.dataset.searchValue = control.value;
            filterScripts();
        };

        control.addEventListener("input", handleControlSearch);
        control.addEventListener("change", handleControlSearch);
        control.addEventListener("keyup", handleControlSearch);
    };

    bindFluentControl();
    if (window.customElements?.whenDefined) {
        window.customElements.whenDefined("fluent-text-input").then(() => {
            window.requestAnimationFrame(bindFluentControl);
        });
    }
    window.setTimeout(bindFluentControl, 0);
}

bindSearchInput();
loadScripts();
