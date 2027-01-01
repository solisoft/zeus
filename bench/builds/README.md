# Build times: iyi, Crystal, Go and Zeus

`run.py` follows [`bench/build_speed.py` of iyi](https://github.com/iyilang/iyi/tree/main/bench): the best of several runs, caches that belong to the script, and a program of 300 types generated in each language from one loop. The compilers take turns. One value of the program changes before each run, so no compiler can answer that there is nothing to do.

```sh
python3 bench/builds/run.py --iyi iyi --crystal crystal --samples iyi/samples/iyi
```

`--samples` has the programs of iyi's repository, for its router. A compiler that is missing has no column.

## Results

Seconds, the best of 2 to 15 runs, on 16 cores that other programs kept busy (a load of about 25). iyi 0.22.0, Crystal 1.22.3, Go 1.27.5, and the source that became Zeus 1.4.0, with clang 23.1.8, on January 1, 2027.

| Program | Build | iyi | Crystal | Go | Zeus |
|---|---|---:|---:|---:|---:|
| hello | check only | 0.186 | 0.805 | | 0.002 |
| | after an edit | 0.335 | 1.875 | 0.179 | 0.057 |
| | optimised | 3.571 | 14.604 | 0.184 | 0.060 |
| | empty caches | 0.408 | 3.410 | 4.494 | 1.293 |
| router | check only | 0.192 | 0.908 | | 0.003 |
| | after an edit | 0.342 | 1.750 | 0.206 | 0.074 |
| | optimised | 4.577 | 15.141 | 0.204 | 0.099 |
| | empty caches | 0.450 | 3.319 | 4.493 | 1.388 |
| 300 types | check only | 0.288 | 1.032 | | 0.024 |
| | after an edit | 0.786 | 2.183 | 1.071 | 0.262 |
| | optimised | 5.238 | 10.360 | 0.814 | 0.437 |
| | empty caches | 0.950 | 4.305 | 5.427 | 1.397 |

`hello` prints one line, and `router` is the router of Kemal without the network, as in iyi's `webapp`: about 150 lines. All of them print the same thing.

## What these numbers do not say

- iyi publishes lower ones: 0.07 s for hello. Its own `bench/build_speed.py`, run here on its released binary, gives 0.34 s, so this machine or its load is slower for it, and not this script.
- "After an edit" is the build that a person waits for while writing. iyi and Crystal do not optimise it, Zeus runs with `-O0`, and Go has one kind of build, which is also its "optimised" row.
- "Empty caches" builds the standard library for Go, and the runtime for Zeus.
- Go has no command in this table that only checks a program.
