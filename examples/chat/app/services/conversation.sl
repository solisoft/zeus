# What a visitor and the model say to each other. The page keeps it, and gives
# all of it with each question. The model is a library made with Zeus, in
# `native/chat.zs`, which answers one question at a time.
class Conversation
  static EXPECTS = "Send {\"said\": [question, answer, …, question]}, with at most 2,000 characters in a question."
  static FAILS = "The model could not answer. The log of the server says why."

  # The questions and the answers in turn, or nil when that is not what came.
  static def read(data)
    return nil unless data.is_a?("hash") && data["said"].is_a?("array")

    said = data["said"]
    return nil if said.length % 2 == 0 || said.length > 100
    unless said.all?(&{ |text|
      text.is_a?("string") && text.length < 20000
    })
      return nil
    end

    asked = said[said.length - 1]
    return nil if asked.blank? || asked.length > 2000

    said
  end

  # Writes the answer as it comes, until its end or until nobody reads it.
  static def go_on(said, out)
    ticket = 0
    try
      native = Zeus.load("chat")
      ticket = Conversation.wait_for(native, out)
      return if ticket == 0

      said.each_with_index do |text, i|
        if i % 2 == 0
          native.question(ticket, text)
        else
          native.answered(ticket, text)
        end
      end
      piece = native.more(ticket)
      while !piece.empty? && out.emit({"text": piece}.to_json)
        piece = native.more(ticket)
      end
      out.emit("{}", "end") if piece.empty?
    catch e
      # It can name files of this computer, which are not for a visitor.
      print("[chat] #{e}")
      out.emit({"error": Conversation.FAILS}.to_json, "stop")
    finally
      native.leave(ticket) if ticket > 0
    end
  end

  # A number for this question, once the model has finished with the others, or
  # 0 when the visitor has left before.
  static def wait_for(native, out)
    ticket = native.start
    turns = 0
    while ticket == 0
      return 0 if turns % 10 == 0 && !out.emit("{}", "wait")

      sleep(0.1)
      turns += 1
      ticket = native.start
    end
    ticket
  end
end
