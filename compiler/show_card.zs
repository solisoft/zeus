# The loops of a program for the graphics card, as text. It is how the tests compare
# them with those of the compiler in Rust: see `src/itself.rs`.
import "./ir.zs"
import "./strides.zs"
import "./shader.zs"
import "./shader_lines.zs"
import "./card.zs"
import "./show_typed.zs"
import "./gen.zs"

def show_cards(m: Module) -> String
  out = "loops\n"
  for one in card_loops(m)
    k = card_kernel(m, one.fn_, one.loop).kernel
    next if k == nil

    out += "== loop #{one.fn_} #{m.loops[one.loop].var}\n"
    for x in k.scalars
      out += "scalar #{x.var} [#{x.path.join(" ")}] #{show_ty(m, x.ty)}\n"
    end
    for a in k.arrays
      out += "array #{a.var} #{show_ty(m, a.item)} #{a.reads} #{a.writes} #{a.whole}\n"
    end
    across = k.across
    if across != nil
      out += "tiles of #{across.size}\n"
      rows = across.rows
      out += _ends(m, rows) if rows != nil
      out += _ends(m, across.columns)
    end
    check = k.check
    out += _nest(m, check, 0) if check != nil
    out += "#{k.code}== halves\n#{k.halves}== grid\n#{k.grid}"
  end
  all = ready_loops(m)
  out += "== small #{small_loops(all, card_loops(m).length).join(" ")}\n#{javascript_loops(all)}\n"
  for k in all
    for words in card_binary(k.kernel)
      out += "words #{words.join(" ")}\n"
    end
  end
  out
end

def _ends(m: Module, e: TurnEnds) -> String
  "from#{show_expr(m, e.from)} to#{show_expr(m, e.to)} #{e.inclusive}\n"
end

def _nest(m: Module, n: Nest, deep: Int) -> String
  before = "  " * deep
  out = "#{before}check #{n.steps.var}\n"
  for x in n.steps.once
    out += "#{before}once #{x.var}#{show_expr(m, x.value)}\n"
  end
  for e in n.all
    out += "#{before}all#{show_expr(m, e)}\n"
  end
  for x in n.places
    out += "#{before}place #{var_of(m, x.arr)}#{show_expr(m, x.at)}\n"
  end
  for i in n.inner
    out += "#{before}most #{i.most} #{_ends(m, TurnEnds.new(i.from, i.to, i.inclusive))}"
    out += _nest(m, i.nest, deep + 1)
  end
  out
end
