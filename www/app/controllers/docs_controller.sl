class DocsController < Controller
  static {
    this.layout = "application"
  }

  # GET /
  def index
    @page = Pages.open("overview")
    render("docs/show")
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
      render("docs/missing", {}, {"status": 404})
    end
  end
end
