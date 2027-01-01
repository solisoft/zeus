class BlogController < Controller
  static {
    this.layout = "application"
  }

  # GET /blog
  def index
    @page = Pages.open("blog")
    @posts = Posts.list()
    render("blog/index", {}, ALONE)
  end

  # GET /blog/:slug
  def show
    @page = Posts.open(req["params"]["slug"])
    if @page.nil?
      @page = NO_PAGE
      return render("docs/missing", {}, LOST)
    end

    render("blog/show", {}, ALONE)
  end
end
