# A page can use several cores, as a demo does, when no other site is in its
# process. Links swap the body, so the first page that is opened decides.
const ALONE = {"headers": {"Cross-Origin-Opener-Policy": "same-origin", "Cross-Origin-Embedder-Policy": "require-corp"}}
const LOST = {"status": 404, "headers": ALONE["headers"]}
const NO_PAGE = {
  "title": "No such page",
  "slug": "",
  "sections": []
}

class DocsController < Controller
  static {
    this.layout = "application"
  }

  # GET /
  def index
    @page = Pages.open("overview")
    render("docs/home", {}, ALONE)
  end

  # Only the portrait shipped with the site ever reaches the library.
  def engraving
    return render_json({"available": false}) unless File.exists("native/engraving.json")

    plate = Zeus.load("engraving")
    light = Bytes.from_base64(slurp("public/images/marble.b64"))
    start = clock()
    ink = plate.engrave(light, 420, false)
    elapsed = (clock() - start) * 1000
    render_json({
      "available": true,
      "ms": elapsed,
      "ink": ink.to_base64
    })
  end

  def search_index
    render_json(Pages.search_index())
  end

  # GET /rain
  def rain
    render_json(Rain.race() ?? {})
  end

  # GET /docs/:page
  def show
    slug = req["params"]["page"]
    return redirect(Pages.path(slug)) if ["overview", "blog"].includes?(slug)
    return redirect(Pages.old(slug)) if Pages.old(slug)

    @page = Pages.open(slug)
    if @page.nil?
      @page = NO_PAGE
      return render("docs/missing", {}, LOST)
    end

    render("docs/show", {}, ALONE)
  end
end
