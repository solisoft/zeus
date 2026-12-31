# Tests of the BPE tokenizer, of `TokenLoader` and of `split_text`.
import "bpe.zs"
import "data.zs"

test("BPE trains deterministically, compresses repetitive text, and roundtrips UTF-8") do
  corpus = "zeus builds fast native code. zeus builds fast arenas. zeus builds fast types! café 🚀"
  t1 = train_bpe(corpus, 290)
  t2 = train_bpe(corpus, 290)
  assert_eq(t1.vocab_size, t2.vocab_size)
  assert(t1.vocab_size > 256 and t1.vocab_size <= 290)
  assert_eq(t1.left, t2.left)
  assert_eq(t1.right, t2.right)

  ids1 = t1.encode(corpus)
  ids2 = t2.encode(corpus)
  assert_eq(ids1, ids2)
  assert(ids1.length < corpus.bytesize)
  assert_eq(t1.decode(ids1), corpus)
  assert_eq(t1.decode(t1.encode("")), "")
  assert_eq(t1.decode(t1.encode("unseen: 12345 — ∑")), "unseen: 12345 — ∑")
end

test("BPE stops early when no adjacent pair repeats") do
  tok = train_bpe("abcdef", 300)
  assert_eq(tok.vocab_size, 256)
  assert_eq(tok.left.length, 0)
  assert_eq(tok.decode(tok.encode("abcdef")), "abcdef")
end

test("BPE takes the pairs that come most often, by hand") do
  # aa comes 4 times. Then ab and (aa)a come twice, and ab is the smaller pair.
  tok = train_bpe("aaabdaaabac", 300)
  assert_eq(tok.left, [97, 97, 256])
  assert_eq(tok.right, [97, 98, 257])
  assert_eq(tok.vocab_size, 259)
  assert_eq(tok.encode("aaabdaaabac"), [258, 100, 258, 97, 99])
  assert_eq(tok.encode("aaa"), [256, 97])
  assert_eq(tok.decode([258, 99]), "aaabc")
end

test("BPE save and load, and the files that are refused") do
  path = "#{getenv("TMPDIR") ?? "."}/zeus-bpe-#{(clock() * 1_000_000.0).to_i}.bin"
  sample = "banana bandana banana bandana"
  tok = train_bpe(sample, 268)
  tok.save(path)
  loaded = load_bpe(path)
  assert(not File.exists("#{path}.part"))
  File.delete(path)
  assert_eq(loaded.vocab_size, tok.vocab_size)
  assert_eq(loaded.left, tok.left)
  assert_eq(loaded.right, tok.right)
  assert_eq(loaded.decode(loaded.encode(sample)), sample)
  assert_raises() do
    loaded.decode([loaded.vocab_size])
  end

  whole = tok.pack
  assert_raises("whole numbers") do
    unpack_bpe(whole.slice(0, 20))
  end
  assert_raises("the length that it says") do
    unpack_bpe(whole.slice(0, whole.length - 8))
  end
  assert_raises("the length that it says") do
    unpack_bpe([257, 1, 97, 98, 0].to_bytes)
  end
  assert_raises("has 257 tokens, not 300") do
    unpack_bpe([300, 1, 97, 98].to_bytes)
  end
  for odd in [[256, 97], [97, 256], [-1, 97], [97, -1]]
    assert_raises("a token that comes after it") do
      unpack_bpe([257, 1, odd[0], odd[1]].to_bytes)
    end
  end
  # Each token is twice the one before: 2 to the power 40 bytes, in a file of 656.
  let bomb: Int[] = [296, 40]
  for _ in 0...2
    bomb.push(97)
    for r in 1...40
      bomb.push(255 + r)
    end
  end
  assert_raises("too long") do
    unpack_bpe(bomb.to_bytes)
  end
end

test("split_text keeps all the text, and whole characters") do
  assert_eq(split_text("abcdefghij", 0.3), ["abcdefg", "hij"])
  text = "é🚀日本 " * 3
  for part in [0.1, 0.25, 0.5, 0.9]
    both = split_text(text, part)
    assert_eq(both[0] + both[1], text)
    assert(both[1].bytesize > 0 and both[1].bytes[0].to_i / 64 != 2)
  end
end

test("TokenLoader gives the same texts as TextLoader, from all over") do
  text = "zeus builds fast native code"
  let ids: Int[] = []
  for b in text.bytes
    ids.push(b.to_i)
  end
  tokens = new_token_loader(ids, 5, 3, 7)
  bytes = new_text_loader(text, 5, 3, 7)
  for _ in 0...4
    one = tokens.next_batch
    other = bytes.next_batch
    assert_eq(one.inputs, other.inputs)
    assert_eq(one.targets, other.targets)
  end

  let places: Int[] = []
  for i in 0...12
    places.push(i)
  end
  loader = new_token_loader(places, 4, 2, 1)
  let seen: Int[] = Array.new(12, 0)
  for _ in 0...100
    batch = loader.next_batch
    for b in 0...2
      seen[batch.inputs[b * 4]] += 1
      for t in 0...4
        assert_eq(batch.inputs[b * 4 + t], batch.inputs[b * 4] + t)
        assert_eq(batch.targets[b * 4 + t], batch.inputs[b * 4] + t + 1)
      end
    end
  end
  # A text of 4 and the token after it can begin at 0 to 7.
  assert_eq(seen.slice(8, 12), [0, 0, 0, 0])
  for place in 0...8
    assert(seen[place] > 10, "a text began #{seen[place]} times at #{place}")
  end
end
