// An address from before the pages were cut, such as /docs/language#hashes, goes to
// the page that has the section now.
{
  const follow = () => {
    const pages = JSON.parse(document.querySelector("[data-moved]")?.dataset.moved ?? "{}");
    const section = location.hash.slice(1);
    const page = Object.keys(pages).find((page) => pages[page].includes(section));
    if (page) location.replace(`/docs/${page}#${section}`);
  };
  window.onhashchange = follow;
  follow();
}
