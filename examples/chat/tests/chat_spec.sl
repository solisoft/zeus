# These specs need neither the model nor the graphics card.
describe("the page") do
  test("asks for a question") do
    response = get("/")
    assert_eq(res_status(response), 200)
    assert(res_body(response).includes?("id=\"question\""))
    assert(res_body(response).includes?("/js/chat.js"))
  end
end

describe("an answer") do
  test("needs a conversation that ends with a question") do
    [
      {},
      {"said": "hello"},
      {"said": []},
      {"said": ["a question", "an answer"]},
      {"said": [""]},
      {"said": [7]}
    ].each do |body|
      response = post("/answers", body)
      assert_eq(res_status(response), 422)
      assert_eq(res_json(response)["error"], Conversation.EXPECTS)
    end
  end

  test("refuses a question that is too long") do
    assert(Conversation.read({"said": ["é" * 2001]}).nil?)
    assert_eq(Conversation.read({"said": ["é" * 2000]}).length, 1)
  end

  test("keeps what was said before") do
    said = ["What is 2 + 2?", "4", "And 3 + 3?"]
    assert_eq(Conversation.read({"said": said}), said)
  end
end
