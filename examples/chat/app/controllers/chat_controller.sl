class ChatController < Controller
  static {
    this.layout = "application"
  }

  # GET /
  def index
    render("chat/index")
  end

  # The answer comes as events, one for each piece of text that the model writes.
  # POST /answers
  def answer
    said = Conversation.read(req["json"])
    return render_json({"error": Conversation.EXPECTS}, 422) if said.nil?

    sse(req) do |out|
      Conversation.go_on(said, out)
    end
  end
end
