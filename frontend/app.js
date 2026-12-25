const API = window.location.port === "3000" ? "http://localhost:8000/api" : "/api";

const statusEl = document.getElementById("status");
const instanceEl = document.getElementById("instance");
const versionEl = document.getElementById("version");
const listEl = document.getElementById("notes-list");
const errorEl = document.getElementById("error");
const form = document.getElementById("note-form");

function showMeta(resp, data) {
  const inst = resp.headers.get("X-Backend-Instance") || (data && data.instance) || "—";
  const ver = resp.headers.get("X-App-Version") || (data && data.version) || "—";
  instanceEl.textContent = "Инстанс: " + inst;
  versionEl.textContent = "Версия: " + ver;
}

async function checkHealth() {
  try {
    const resp = await fetch(API + "/health");
    const data = await resp.json();
    showMeta(resp, data);
    statusEl.textContent = resp.ok ? "БД: подключена" : "БД: ошибка";
  } catch {
    statusEl.textContent = "Бэкенд: недоступен";
  }
}

async function loadNotes() {
  try {
    const resp = await fetch(API + "/notes");
    const data = await resp.json();
    showMeta(resp, data);

    listEl.innerHTML = "";
    if (!data.notes || data.notes.length === 0) {
      listEl.innerHTML = "<li>Заметок пока нет</li>";
      return;
    }

    for (const note of data.notes) {
      const li = document.createElement("li");

      const info = document.createElement("div");
      const title = document.createElement("strong");
      title.textContent = note.title;
      info.appendChild(title);

      if (note.text) {
        const text = document.createElement("div");
        text.className = "note-text";
        text.textContent = note.text;
        info.appendChild(text);
      }

      const btn = document.createElement("button");
      btn.className = "delete-btn";
      btn.textContent = "Удалить";
      btn.onclick = () => deleteNote(note.id);

      li.appendChild(info);
      li.appendChild(btn);
      listEl.appendChild(li);
    }
  } catch (err) {
    listEl.innerHTML = "<li>Ошибка загрузки заметок</li>";
  }
}

async function deleteNote(id) {
  await fetch(API + "/notes/" + id, { method: "DELETE" });
  await loadNotes();
}

form.addEventListener("submit", async (e) => {
  e.preventDefault();
  errorEl.textContent = "";

  const title = document.getElementById("title").value.trim();
  const text = document.getElementById("text").value.trim();

  try {
    const resp = await fetch(API + "/notes", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ title, text }),
    });
    if (!resp.ok) {
      const err = await resp.json();
      errorEl.textContent = err.detail || "Ошибка сохранения";
      return;
    }
    document.getElementById("title").value = "";
    document.getElementById("text").value = "";
    await loadNotes();
  } catch {
    errorEl.textContent = "Не удалось подключиться к серверу";
  }
});

document.getElementById("refresh").addEventListener("click", () => {
  checkHealth();
  loadNotes();
});

checkHealth();
loadNotes();
