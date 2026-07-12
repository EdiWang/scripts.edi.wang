const DATA_URL = "scripts.json";

const listElement = document.querySelector("#script-list");
const statusElement = document.querySelector("#status");
const searchInput = document.querySelector("#search-input");
const visibleCountElement = document.querySelector("#visible-count");
const cardTemplate = document.querySelector("#script-card-template");
const usageTemplate = document.querySelector("#usage-template");

let scripts = [];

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
        window.setTimeout(() => {
            button.textContent = originalLabel;
            button.classList.remove("is-copied");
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

function renderScripts(items) {
    listElement.replaceChildren();
    visibleCountElement.textContent = String(items.length);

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
            meta.append(createChip("Administrator"));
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

function filterScripts() {
    const query = searchInput.value.trim().toLocaleLowerCase();

    if (!query) {
        renderScripts(scripts);
        return;
    }

    renderScripts(
        scripts.filter((script) => {
            const searchableText = `${script.name} ${script.description}`.toLocaleLowerCase();
            return searchableText.includes(query);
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
        renderScripts(scripts);
    } catch (error) {
        visibleCountElement.textContent = "0";
        setStatus(`Unable to load scripts.json. ${error.message}`, "error");
    }
}

searchInput.addEventListener("input", filterScripts);
loadScripts();
