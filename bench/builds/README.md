# Build times: iyi, Crystal with Kemal, Go and Zeus

`run.py` follows [`bench/build_speed.py` of iyi](https://github.com/iyilang/iyi/tree/main/bench): the best of several runs, caches that belong to the script, and a program of 300 types generated in each language from one loop. The compilers take turns. One value of the program changes before each run, so no compiler can answer that there is nothing to do.

```sh
python3 bench/builds/run.py --iyi iyi --crystal crystal --kemal FOLDER --samples iyi/samples/iyi
```

`--kemal` is a folder where `shards install` put Kemal, and `--samples` has the programs of iyi's repository. A compiler that is missing has no column.

## Results

Seconds, the best of 2 to 15 runs, on 16 cores that other programs kept busy (a load of 20 to 27). iyi 0.22.0, Crystal 1.22.3, Kemal 1.15.0, Go 1.27.5, and Zeus with clang 23.1.8, on January 1, 2027.

| Program | Build | iyi | Crystal | Go | Zeus |
|---|---|---:|---:|---:|---:|
| hello | check | 0.203 | 0.836 | | 0.002 |
| | after an edit | 0.316 | 1.910 | 0.186 | 0.061 |
| | optimised | 3.256 | 13.929 | 0.182 | 0.058 |
| | empty caches | 0.399 | 3.297 | 4.376 | 1.247 |
| 300 types | check | 0.288 | 0.997 | | 0.028 |
| | after an edit | 0.748 | 2.205 | 1.144 | 0.255 |
| | optimised | 5.349 | 16.706 | 1.093 | 0.529 |
| | empty caches | 0.980 | 4.394 | 5.394 | 1.552 |
| router | check | 0.198 | | | 0.003 |
| | after an edit | 0.361 | | 0.203 | 0.072 |
| | optimised | 4.686 | | 0.197 | 0.096 |
| | empty caches | 0.455 | | 4.361 | 1.315 |
| web server | check | | 2.742 | | |
| | after an edit | | 6.129 | 0.476 | |
| | optimised | | 59.550 | 0.511 | |
| | empty caches | | 23.220 | 9.535 | |

## What these numbers do not say

- iyi publishes lower ones: 0.07 s for hello. Its own `bench/build_speed.py`, run here on its released binary, gives 0.34 s, so this machine or its load is slower for it, and not this script.
- "After an edit" is the build that a person waits for while writing. iyi and Crystal do not optimise it, Zeus runs with `-O0`, and Go has one kind of build, which is also its "optimised" row.
- "Empty caches" builds the standard library for Go, and the runtime for Zeus.
- Zeus has no HTTP server, and the `webapp` of iyi opens no socket. So `router` is the same program without a network, for iyi, Go and Zeus, and the web server is for Kemal and Go only.
- Go has no command in this table that only checks a program.
