const menu = document.querySelector(".menu");
const header = document.querySelector(".top");
function updateHeader() {
  const visible = window.scrollY >= 64;
  header.classList.toggle("visible", visible);
  if (!visible && menu.getAttribute("aria-expanded") === "true") {
    menu.setAttribute("aria-expanded", "false");
  }
}
document.documentElement.classList.add("scroll-header");
updateHeader();
window.addEventListener("scroll", updateHeader, { passive: true });

menu.hidden = false;
menu.addEventListener("click", () => {
  menu.setAttribute("aria-expanded", String(menu.getAttribute("aria-expanded") !== "true"));
});
document.querySelector("nav").addEventListener("click", () => menu.setAttribute("aria-expanded", "false"));
header.addEventListener("focusout", event => {
  if (!header.contains(event.relatedTarget)) menu.setAttribute("aria-expanded", "false");
});
document.addEventListener("keydown", event => {
  if (event.key === "Escape" && menu.getAttribute("aria-expanded") === "true") {
    menu.setAttribute("aria-expanded", "false");
    menu.focus();
  }
});

const demo = document.querySelector(".hero video");
const playback = document.querySelector(".playback");
const motion = window.matchMedia("(prefers-reduced-motion: reduce)");
let playDemo = !motion.matches;
let onScreen = false;

function updateDemo() {
  if (!onScreen || !playDemo || document.hidden) {
    demo.pause();
    return;
  }
  demo.play().catch(error => {
    if (error.name !== "AbortError") playDemo = false;
  });
}
function updatePlaybackButton() {
  const label = demo.paused ? playback.dataset.play : playback.dataset.pause;
  playback.setAttribute("aria-label", label);
  playback.title = label;
  playback.classList.toggle("playing", !demo.paused);
}
demo.addEventListener("play", updatePlaybackButton);
demo.addEventListener("pause", updatePlaybackButton);
demo.addEventListener("error", () => { playback.hidden = true; });
playback.addEventListener("click", () => {
  playDemo = demo.paused;
  updateDemo();
});
motion.addEventListener("change", () => {
  playDemo = !motion.matches;
  updateDemo();
});
document.addEventListener("visibilitychange", updateDemo);
new IntersectionObserver(([entry]) => {
  onScreen = entry.intersectionRatio >= 0.25;
  updateDemo();
}, { threshold: 0.25 }).observe(demo);
updatePlaybackButton();
playback.hidden = false;

const init = document.getElementById("init");
const setting = document.querySelector("#install .setting code");
const language = document.querySelector(".lang");
const alternate = new URL(language.href);
const initial = new URLSearchParams(location.search).get("init");
function updateLanguageLink() {
  alternate.hash = location.hash;
  language.href = alternate.href;
}
function showTopic() {
  const topic = document.getElementById(location.hash.slice(1));
  if (topic?.matches("details")) {
    topic.open = true;
    topic.scrollIntoView();
  }
  updateLanguageLink();
}
window.addEventListener("hashchange", showTopic);
showTopic();
function selectInit() {
  setting.textContent = 'nixithos.init = "' + init.value + '";';
  alternate.searchParams.set("init", init.value);
  updateLanguageLink();
}
init.closest("label").hidden = false;
init.addEventListener("change", selectInit);
if (Array.from(init.options).some(option => option.value === initial)) {
  init.value = initial;
  selectInit();
}

// Keep shell prompts and sample output out of the clipboard.
const ru = document.documentElement.lang === "ru";
if (navigator.clipboard?.writeText) {
  document.querySelectorAll("pre.term:not(.setting)").forEach(term => {
    const prompts = [...term.querySelectorAll(".p")];
    const commands = prompts.length
      ? prompts.map(prompt => prompt.nextSibling.textContent.trim()).join("\n")
      : term.textContent.trim();
    const button = document.createElement("button");
    button.type = "button";
    button.className = "copy";
    const label = ru ? "Копировать команды" : "Copy commands";
    button.title = label;
    button.setAttribute("aria-label", label);
    button.innerHTML = '<svg aria-hidden="true" width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="8" y="8" width="13" height="13" rx="2"/><path d="M16 5V4a1 1 0 0 0-1-1H4a1 1 0 0 0-1 1v11a1 1 0 0 0 1 1h1"/></svg>';
    const status = document.createElement("span");
    status.className = "copy-status";
    status.setAttribute("role", "status");
    let timer;
    button.addEventListener("click", async () => {
      clearTimeout(timer);
      try {
        await navigator.clipboard.writeText(commands);
        status.textContent = ru ? "Скопировано" : "Copied";
      } catch {
        status.textContent = ru ? "Выдели и скопируй вручную" : "Select and copy manually";
      }
      timer = setTimeout(() => { status.textContent = ""; }, 3000);
    });
    const wrapper = document.createElement("div");
    wrapper.className = "snippet";
    term.replaceWith(wrapper);
    wrapper.append(term, button, status);
  });
}
