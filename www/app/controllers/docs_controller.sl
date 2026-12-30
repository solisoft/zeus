# A page can use several cores, as a demo does, when no other site is in its
# process. Links swap the body, so the first page that is opened decides.
const ALONE = {"headers": {"Cross-Origin-Opener-Policy": "same-origin", "Cross-Origin-Embedder-Policy": "require-corp"}}

class DocsController < Controller
  static {
    this.layout = "application"
  }

  # GET /
  def index
    @page = Pages.open("overview")
    render("docs/home", {}, ALONE)
  end

  # GET /docs/:page
  def show
    return redirect("/") if req["params"]["page"] == "overview"

    @page = Pages.open(req["params"]["page"])
    if @page.nil?
      @page = {
        "title": "No such page",
        "slug": "",
        "sections": []
      }
      return render("docs/missing", {}, {
        "status": 404,
        "headers": ALONE["headers"]
      })
    end

    render("docs/show", {}, ALONE)
  end
end
