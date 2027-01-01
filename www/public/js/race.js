// "Again" under the two texts of a post: what has moved moves once more. The page
// keeps this script when it changes what it shows, so it listens to the document.
document.addEventListener("click", (event) => {
  const figure = event.target.closest?.("[data-again]")?.closest("figure");
  if (!figure) return;
  // A browser forgets an animation that is over. Without the class for one layout,
  // they all begin again.
  figure.classList.add("still");
  void figure.offsetWidth;
  figure.classList.remove("still");
});
