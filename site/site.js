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

const toolsSection = document.querySelector(".tools");
if (toolsSection && "ResizeObserver" in window) {
  const walls = ["brickwork", "brickwork brickwork-right"].map(className => {
    const wall = document.createElement("div");
    wall.className = className;
    wall.setAttribute("aria-hidden", "true");
    toolsSection.append(wall);
    return wall;
  });
  let wallWidth = 0;
  let courseHeight = 0;
  let columns = 0;
  let slopeStart = 0;
  let taperBricks = 0;
  let layingUntil = 0;

  const watchTopics = new MutationObserver(changes => {
    layingUntil = changes.some(({ target }) => target.open) ? performance.now() + 700 : 0;
  });
  watchTopics.observe(toolsSection, { subtree: true, attributes: true, attributeFilter: ["open"] });

  const watchWalls = new ResizeObserver(() => {
    const width = walls[0].clientWidth;
    if (!width) {
      wallWidth = 0;
      walls.forEach(wall => wall.replaceChildren());
      return;
    }

    const height = toolsSection.getBoundingClientRect().height;
    const resized = width !== wallWidth;
    if (resized) {
      wallWidth = width;
      columns = Math.max(width >= 270 ? 3 : 2, Math.round(width / 125));
      courseHeight = Math.round(width / (columns + .5) / 2);
      taperBricks = Math.max(1, columns - Math.max(2, Math.floor(columns / 2)));
      const visibleCourses = Math.floor(height / courseHeight);
      slopeStart = Math.max(0, Math.floor((visibleCourses - 2 * taperBricks) / 2));
      for (const wall of walls) {
        wall.replaceChildren();
        wall.style.setProperty("--course-height", `${courseHeight}px`);
      }
    }

    const courseCount = Math.floor(height / courseHeight);
    const animate = !resized && performance.now() < layingUntil;
    for (const wall of walls) {
      while (wall.childElementCount > courseCount) wall.lastElementChild.remove();
      const firstNewRow = wall.childElementCount;
      for (let row = firstNewRow; row < courseCount; row++) {
        const course = document.createElement("div");
        course.className = "brick-course";
        const slopeRow = row - slopeStart;
        const removed = Math.min(taperBricks, Math.max(0, Math.floor(slopeRow / 2) + 1));
        const staggered = slopeRow % 2 === 0;
        // The extra brick hangs past the outer edge, leaving the inside ends whole.
        const brickCount = columns - removed + Number(staggered);
        const brickWidthPercent = 100 / (columns + .5);
        course.style.setProperty("--course-width", `${brickCount * brickWidthPercent}%`);
        course.style.setProperty("--course-offset", `${staggered ? -brickWidthPercent / 2 : 0}%`);
        for (let brickIndex = 0; brickIndex < brickCount; brickIndex++) {
          const brick = document.createElement("span");
          brick.className = "brick";
          const sample = (row + brickIndex * 3) % 4;
          brick.style.setProperty("--brick-sample", `${100 * sample / 3}%`);
          if (animate) {
            brick.classList.add("brick-laying");
            brick.style.setProperty("--brick-delay", `${Math.min(180, (row - firstNewRow) * 27 + brickIndex * 24)}ms`);
          }
          course.append(brick);
        }
        wall.append(course);
      }
    }
  });
  watchWalls.observe(toolsSection);
}
