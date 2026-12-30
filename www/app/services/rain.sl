# The rain of examples/island.zs, line for line, for the comparison on the page.
const SIDE = 400
const ISLAND = 8

class Rain
  static measured = nil

  # How many drops Soli lets fall in a quarter of a second, alone and with Zeus.
  # Nothing comes from the visitor and the answer is kept: it is measured once.
  static def race
    return nil unless File.exists("native/island.json")

    Rain.measured ||= {
      "soli": Rain._in_time(500, fn(land, wet, k) { Rain.fall(land, wet, SIDE, 500, k) }),
      "zeus": Rain._in_time(5000, fn(land, wet, k) { Zeus.load("island").rain(land, wet, SIDE, 5000, k) })
    }
  end

  static def _in_time(drops, fall)
    land = Floats.new(SIDE * SIDE)
    wet = Floats.new(SIDE * SIDE)
    Zeus.load("island").rise(land, SIDE, ISLAND)
    times = 0
    start = clock()
    while clock() - start < 0.25
      fall(land, wet, times)
      times += 1
    end
    {"drops": drops, "times": times}
  end

  static def fall(land, wet, side, drops, seed)
    dice = (seed * 7919 + 12345) % 2147483648
    for drop in 0 ... drops
      dice = (dice * 1103515245 + 12345) % 2147483648
      x = 4.0 + dice.to_f / 2147483648.0 * (side - 9)
      dice = (dice * 1103515245 + 12345) % 2147483648
      y = 4.0 + dice.to_f / 2147483648.0 * (side - 9)
      goes_x = 0.0
      goes_y = 0.0
      speed = 1.0
      water = 1.0
      earth = 0.0
      for turn in 0 ... 64
        i = x.to_i
        j = y.to_i
        u = x - i
        v = y - j
        at = j * side + i
        a = land[at]
        b = land[at + 1]
        c = land[at + side]
        d = land[at + side + 1]
        height = (a * (1.0 - u) + b * u) * (1.0 - v) + (c * (1.0 - u) + d * u) * v
        if height < -0.004
          if a < -0.006
            left = earth < 0.02 ? earth : 0.02
            land[at] = a + left * 0.2
          end
          break
        end
        goes_x = goes_x * 0.06 - ((b - a) * (1.0 - v) + (d - c) * v) * 0.94
        goes_y = goes_y * 0.06 - ((c - a) * (1.0 - u) + (d - b) * u) * 0.94
        long = (goes_x * goes_x + goes_y * goes_y).sqrt
        break if long < 0.0000001

        goes_x = goes_x / long
        goes_y = goes_y / long
        x += goes_x
        y += goes_y
        break if x < 4.0 || y < 4.0 || x > side - 5 || y > side - 5

        i = x.to_i
        j = y.to_i
        u = x - i
        v = y - j
        to = j * side + i
        next_height = (land[to] * (1.0 - u) + land[to + 1] * u) * (1.0 - v)
        + (land[to + side] * (1.0 - u) + land[to + side + 1] * u) * v
        falls = next_height - height
        steep = -falls > 0.0005 ? -falls : 0.0005
        room = steep * speed * water * 5.0
        if earth > room || falls > 0.0
          leaves = (earth - room) * 0.3
          leaves = falls < earth ? falls : earth if falls > 0.0
          earth -= leaves
          u = x - goes_x - at % side
          v = y - goes_y - at / side
          land[at] = land[at] + leaves * (1.0 - u) * (1.0 - v)
          land[at + 1] = land[at + 1] + leaves * u * (1.0 - v)
          land[at + side] = land[at + side] + leaves * (1.0 - u) * v
          land[at + side + 1] = land[at + side + 1] + leaves * u * v
        else
          takes = (room - earth) * 0.28
          takes = -falls if takes > -falls
          earth += takes
          for q in -2 .. 2
            for p in -2 .. 2
              far = p * p + q * q
              next if far > 5

              share = 0.14
              share = 0.08 if far == 1
              share = 0.06 if far == 2
              share = 0.045 if far == 4
              share = 0.015 if far == 5
              k = at + q * side + p
              land[k] = land[k] - takes * share
            end
          end
        end
        wet[to] = wet[to] + water * 0.05
        fast = speed * speed - falls * 4.0
        fast = 0.0 if fast < 0.0
        fast = 9.0 if fast > 9.0
        speed = fast.sqrt
        water = water * 0.985
      end
    end
  end
end
