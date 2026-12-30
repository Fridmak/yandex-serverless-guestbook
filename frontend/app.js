(() => {
  "use strict";

  const FRONTEND_VERSION = "1.1.0";
  const PROBE_REQUESTS = 12;
  const THEME_KEY = "guestbook.theme";
  const THEME_COLORS = { dark: "#0a0a0a", light: "#ffffff" };

  const els = {
    form: document.getElementById("message-form"),
    author: document.getElementById("author"),
    text: document.getElementById("text"),
    charCount: document.getElementById("char-count"),
    submitButton: document.getElementById("submit-button"),
    formStatus: document.getElementById("form-status"),
    probeButton: document.getElementById("probe-button"),
    probeSummary: document.getElementById("probe-summary"),
    probeChips: document.getElementById("probe-chips"),
    backendCard: document.getElementById("backend-card"),
    backendReplica: document.getElementById("backend-replica"),
    backendVersion: document.getElementById("backend-version"),
    frontendVersionBadge: document.getElementById("frontend-version-badge"),
    messagesList: document.getElementById("messages-list"),
    messagesCount: document.getElementById("messages-count"),
    emptyState: document.getElementById("empty-state"),
    feedStatus: document.getElementById("feed-status"),
    refreshButton: document.getElementById("refresh-button"),
  };

  const state = {
    messages: [],
    sending: false,
    probing: false,
  };

  function pluralizeRecords(count) {
    const mod10 = count % 10;
    const mod100 = count % 100;
    if (mod10 === 1 && mod100 !== 11) return `${count} запись`;
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return `${count} записи`;
    return `${count} записей`;
  }

  function replicaLetter(replica) {
    if (!replica) return "?";
    const match = /replica-([a-z0-9]+)/i.exec(replica);
    return match ? match[1].toUpperCase() : replica.toUpperCase();
  }

  function replicaClass(replica) {
    const letter = replicaLetter(replica);
    if (letter === "A") return "chip-a";
    if (letter === "B") return "chip-b";
    return "chip-error";
  }

  function updateBackendBadge(data) {
    if (!data || !data.replica) return;
    els.backendReplica.textContent = data.replica;
    els.backendVersion.textContent = `v${data.backend_version || "?"}`;
    els.backendCard.dataset.replica = data.replica;
  }

  async function api(path, options = {}) {
    const headers = { Accept: "application/json", ...(options.headers || {}) };
    if (options.body) headers["Content-Type"] = "application/json";
    const response = await fetch(path, {
      ...options,
      cache: "no-store",
      headers,
    });
    let data = {};
    try {
      data = await response.json();
    } catch (_) {
      data = {};
    }
    if (data && data.replica) updateBackendBadge(data);
    if (!response.ok) {
      throw new Error(data.message || data.error || `HTTP ${response.status}`);
    }
    return data;
  }

  function formatTimestamp(value) {
    if (!value) return "";
    const date = new Date(value);
    if (Number.isNaN(date.getTime())) return String(value);
    return new Intl.DateTimeFormat("ru-RU", {
      day: "numeric",
      month: "short",
      year: "numeric",
      hour: "2-digit",
      minute: "2-digit",
    }).format(date);
  }

  function renderMessages() {
    els.messagesList.replaceChildren();
    els.messagesCount.textContent = pluralizeRecords(state.messages.length);
    els.emptyState.hidden = state.messages.length > 0;

    for (const message of state.messages) {
      const card = document.createElement("article");
      card.className = "message-card";

      const author = String(message.author || "Гость");
      const avatar = document.createElement("div");
      avatar.className = `avatar avatar-${[...author].reduce((sum, ch) => sum + ch.codePointAt(0), 0) % 4}`;
      avatar.textContent = (author.trim()[0] || "?").toUpperCase();
      avatar.setAttribute("aria-hidden", "true");

      const body = document.createElement("div");
      body.className = "message-body";

      const meta = document.createElement("div");
      meta.className = "message-meta";

      const authorEl = document.createElement("span");
      authorEl.className = "message-author";
      authorEl.textContent = author;

      const timeEl = document.createElement("time");
      timeEl.className = "message-time";
      timeEl.dateTime = message.created_at || "";
      timeEl.textContent = formatTimestamp(message.created_at);

      meta.append(authorEl, timeEl);

      const text = document.createElement("p");
      text.className = "message-text";
      text.textContent = String(message.text || "");

      body.append(meta, text);
      card.append(avatar, body);
      els.messagesList.append(card);
    }
  }

  function showFeedStatus(message) {
    if (!message) {
      els.feedStatus.hidden = true;
      els.feedStatus.textContent = "";
      return;
    }
    els.feedStatus.hidden = false;
    els.feedStatus.textContent = message;
  }

  async function loadMessages(showStatus = true) {
    els.refreshButton.disabled = true;
    if (showStatus) showFeedStatus("");
    try {
      const data = await api("/api/messages");
      state.messages = Array.isArray(data.messages) ? data.messages : [];
      renderMessages();
    } catch (error) {
      showFeedStatus(`Не удалось загрузить сообщения: ${error.message}`);
    } finally {
      els.refreshButton.disabled = false;
    }
  }

  function setFormStatus(message, kind = "") {
    els.formStatus.textContent = message;
    els.formStatus.dataset.kind = kind;
  }

  function updateCounter() {
    els.charCount.textContent = String(els.text.value.length);
  }

  els.text.addEventListener("input", updateCounter);

  els.form.addEventListener("submit", async (event) => {
    event.preventDefault();
    if (state.sending) return;

    const author = els.author.value.trim();
    const text = els.text.value.trim();
    if (!author) {
      setFormStatus("Укажите имя.", "error");
      els.author.focus();
      return;
    }
    if (!text) {
      setFormStatus("Напишите сообщение.", "error");
      els.text.focus();
      return;
    }

    state.sending = true;
    els.submitButton.disabled = true;
    setFormStatus("Сохраняем в Serverless YDB…");
    try {
      await api("/api/messages", {
        method: "POST",
        body: JSON.stringify({ author, text }),
      });
      els.text.value = "";
      updateCounter();
      setFormStatus("Сообщение сохранено в YDB.", "success");
      await loadMessages(false);
    } catch (error) {
      setFormStatus(`Не удалось отправить: ${error.message}`, "error");
    } finally {
      state.sending = false;
      els.submitButton.disabled = false;
    }
  });

  els.refreshButton.addEventListener("click", () => loadMessages(true));

  async function runProbe() {
    if (state.probing) return;
    state.probing = true;
    els.probeButton.disabled = true;
    els.probeSummary.textContent = `Отправляем ${PROBE_REQUESTS} запросов через API Gateway…`;
    els.probeChips.replaceChildren();

    const requests = Array.from({ length: PROBE_REQUESTS }, (_, index) =>
      api(`/api/health?probe=${index}&t=${Date.now()}`)
        .then((data) => ({ ok: true, replica: data.replica, version: data.backend_version }))
        .catch((error) => ({ ok: false, error: error.message }))
    );
    const results = await Promise.all(requests);

    const counts = new Map();
    for (const result of results) {
      if (result.ok) {
        counts.set(result.replica, (counts.get(result.replica) || 0) + 1);
      }
    }

    for (const result of results) {
      const chip = document.createElement("span");
      if (result.ok) {
        chip.className = `chip ${replicaClass(result.replica)}`;
        chip.textContent = `${replicaLetter(result.replica)} · v${result.version || "?"}`;
        chip.title = result.replica;
      } else {
        chip.className = "chip chip-error";
        chip.textContent = "ошибка";
        chip.title = result.error;
      }
      els.probeChips.append(chip);
    }

    const total = results.filter((result) => result.ok).length;
    if (total === 0) {
      els.probeSummary.textContent = "Все запросы завершились ошибкой. Проверьте API Gateway и функции.";
    } else {
      const parts = [...counts.entries()]
        .sort(([a], [b]) => a.localeCompare(b))
        .map(([replica, count]) => `${replica}: ${count}`);
      const both = counts.size > 1;
      els.probeSummary.textContent =
        `${parts.join(" · ")}. ` +
        (both
          ? "Оба плеча canary-релиза получили запросы."
          : "Пока ответила одна реплика — повторите проверку.");
    }

    state.probing = false;
    els.probeButton.disabled = false;
  }

  els.probeButton.addEventListener("click", runProbe);

  function applyTheme(theme, persist) {
    const next = theme === "light" ? "light" : "dark";
    document.documentElement.setAttribute("data-theme", next);
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.setAttribute("content", THEME_COLORS[next]);
    document.querySelectorAll("[data-theme-btn]").forEach((button) => {
      button.setAttribute("aria-pressed", String(button.getAttribute("data-theme-btn") === next));
    });
    if (persist) {
      try {
        localStorage.setItem(THEME_KEY, next);
      } catch (error) {
        /* storage is optional */
      }
    }
  }

  document.querySelectorAll("[data-theme-btn]").forEach((button) => {
    button.addEventListener("click", () => applyTheme(button.getAttribute("data-theme-btn"), true));
  });
  applyTheme(document.documentElement.getAttribute("data-theme") || "dark", false);

  els.frontendVersionBadge.textContent = `v${FRONTEND_VERSION}`;
  document.querySelectorAll("[data-frontend-version]:not(body)").forEach((node) => {
    node.textContent = FRONTEND_VERSION;
  });

  loadMessages(true);
})();
