const menu = document.querySelector(".menu");
menu.hidden = false;
menu.addEventListener("click", () => {
  menu.setAttribute("aria-expanded", String(menu.getAttribute("aria-expanded") !== "true"));
});
document.querySelector("nav").addEventListener("click", () => menu.setAttribute("aria-expanded", "false"));
document.addEventListener("keydown", event => {
  if (event.key === "Escape" && menu.getAttribute("aria-expanded") === "true") {
    menu.setAttribute("aria-expanded", "false");
    menu.focus();
  }
});

const choices = document.querySelectorAll(".inits button");
const routes = document.querySelectorAll(".wires path");
choices.forEach((choice, index) => {
  choice.addEventListener("click", () => {
    choices.forEach(button => button.setAttribute("aria-pressed", String(button === choice)));
    routes.forEach((path, i) => path.classList.toggle("active", i === index));
    document.querySelector(".sample b").textContent = '"' + choice.dataset.name + '"';
    document.querySelector(".sample strong").textContent = choice.dataset.pid;
  });
});

const screenshot = document.getElementById("screenshot");
const gallery = document.querySelectorAll(".gallery a[aria-current]");
gallery.forEach(link => {
  link.addEventListener("click", event => {
    if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    gallery.forEach(item => item.setAttribute("aria-current", String(item === link)));
    screenshot.href = link.href;
    screenshot.firstElementChild.src = link.href;
    screenshot.firstElementChild.alt = link.textContent;
  });
});
