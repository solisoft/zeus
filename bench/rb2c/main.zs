# `main CASE ROUNDS` prints "milliseconds answer" for each round, as the program
# of rb2c does. Without a case, it only starts and says ok.
import "./work.zs"

def answer(name: String, sound: Float[], text: Byte[], orders: String) -> String
  case name
  when "fib" then "#{fib(30)}"
  when "loudness" then "#{loudness(sound).round(9)}"
  when "bytes" then "#{bytes(text)}"
  when "report" then "#{report(orders, 1)}"
  else
    total = 0
    for piece in 0...PIECES
      total += primes(piece) if name == "primes"
      total += mandel(piece) if name == "mandel"
    end
    "#{total}"
  end
end

args = System.argv
if args.length < 2
  print("ok")
else
  let sound: Float[] = []
  let text: Byte[] = []
  orders = ""
  case args[0]
  when "loudness"
    for i in 0...1_000_000
      sound.push(Math.sin(i / 9.0))
    end
  when "bytes"
    for i in 0...1_000_000
      text.push((i * i).to_byte)
    end
  when "report"
    let all: Order[] = []
    for id in 0...20_000
      all.push(Order.new(id, "city #{id % 97}", id % 1000))
    end
    orders = JSON.stringify(all)
  end
  for _i in 0...args[1].to_i
    arena
      start = clock()
      said = answer(args[0], sound, text, orders)
      print("#{(clock() - start) * 1000.0} #{said}")
    end
  end
end
