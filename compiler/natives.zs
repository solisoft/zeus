# The functions of the runtime that take values and give one: most of what texts
# and arrays can do. Here they are as lines of text: the table, the names of the
# method, how many arguments it cannot do without, the function of the runtime,
# what it takes and what it gives (`i` Int, `f` Float, `b` Bool, `s` String, `a`
# array, `x` array of anything, `p` String or nil, `n` nothing), and what it does:
# `m` makes something, `s` shares parts of the first value, `f` can fail, `R`
# reads files or the environment, `C` changes them, `V` varies.

struct Native
  table: String
  names: String[]
  least: Int
  name: String
  takes: String[]
  gives: String
  makes: Bool
  shares: Bool
  fails: Bool
  reads: Bool
  changes: Bool
end

def new_natives -> Native[]
  let out: Native[] = []
  for line in _lines()
    p = line.split(" ")
    let takes: String[] = []
    takes = p[4].chars if p[4] != "-"
    does = p[6]
    out.push(
      Native.new(
        table: p[0],
        names: p[1].split("/"),
        least: p[2].to_i,
        name: p[3],
        takes: takes,
        gives: p[5],
        makes: does.includes?("m"),
        shares: does.includes?("s"),
        fails: does.includes?("f"),
        reads: does.includes?("R") or does.includes?("V"),
        changes: does.includes?("C")
    )
    )
  end
  out
end

def _lines -> String[]
  [
    "TEXT split 0 str_split ss a ms",
    "TEXT lines 0 str_lines s a ms",
    "TEXT chars 0 str_list s a ms",
    "TEXT substring 2 str_between sii s s",
    "TEXT substring 1 str_from si s s",
    "TEXT trim/strip 0 str_trim s s s",
    "TEXT lstrip 0 str_ltrim s s s",
    "TEXT rstrip 0 str_rtrim s s s",
    "TEXT delete_prefix 1 str_without_start ss s s",
    "TEXT delete_suffix 1 str_without_end ss s s",
    "TEXT index_of 1 str_index ss i -",
    "TEXT count 1 str_count ss i -",
    "TEXT includes?/include?/contains?/contains 1 str_has ss b -",
    "TEXT starts_with?/starts_with 1 str_starts ss b -",
    "TEXT ends_with?/ends_with 1 str_ends ss b -",
    "TEXT replace 2 str_replace sss s m",
    "TEXT upcase/uppercase 0 str_upcase s s m",
    "TEXT downcase/lowercase 0 str_downcase s s m",
    "TEXT capitalize 0 str_capitalize s s m",
    "TEXT reverse 0 str_reverse s s m",
    "TEXT lpad 1 str_lpad sis s mf",
    "TEXT rpad 1 str_rpad sis s mf",
    "TEXT to_i 0 str_to_i s i -",
    "TEXT to_i 1 str_to_i_base si i f",
    "TEXT to_f 0 str_to_f s f -",
    "TEXT ord 0 str_ord s i f",
    "FILE read 1 file_read s s mfR",
    "FILE lines 1 file_read s s mfR",
    "FILE read_part 3 file_read_part sii s mfR",
    "FILE write 2 file_write ss n fC",
    "FILE append 2 file_append ss n fC",
    "FILE exists 1 file_exists s b R",
    "FILE is_file 1 file_is_file s b R",
    "FILE is_dir 1 file_is_dir s b R",
    "FILE size 1 file_size s i fR",
    "FILE glob 1 file_glob s a mR",
    "FILE delete 1 file_delete s n fC",
    "FILE rename 2 file_rename ss n fC",
    "FILE copy 2 file_copy ss n fC",
    "SYSTEM argv 0 argv - a mR",
    "SYSTEM status 1 status a i fC",
    "SYSTEM warn 1 warn s n C",
    "GPU ready? 0 card_ready - b V",
    "CALLS input 0 input s p mC",
    "CALLS getenv 1 getenv s p mR",
    "CALLS hasenv 1 hasenv s b R",
    "CALLS mkdir_p 1 mkdir_p s n fC",
    "ONE REPEAT 0 str_repeat si s mf",
    "ONE READ_INT 0 str_int s i f",
    "ONE READ_FLOAT 0 str_float s f f",
    "ONE CHR 0 int_chr i s mf",
    "ONE CBRT 0 cbrt f f -",
    "ONE GCD 0 gcd ii i f",
    "ONE LCM 0 lcm ii i f",
    "ONE RANDOM 0 random - f V",
    "ONE TO_BASE 0 int_base ii s mf",
    "ONE ROUND_TO 0 round_to fib f -",
    "ONE JOIN 0 array_text asi s m",
    "ONE SAME 0 array_same aai b -",
    "ONE TAKE 0 array_take xi x msf",
    "ONE DROP 0 array_drop xi x msf",
    "ONE SLICE 0 array_slice xii x ms",
    "ONE REVERSE 0 array_reverse x x ms",
    "ONE ADD 0 array_add xx x ms",
    "ONE WRITE_BYTES 0 file_write_bytes sa n fC",
    "ONE APPEND_BYTES 0 file_append_bytes sa n fC",
    "ONE QUOTE 0 str_quote s s m"
  ]
end
