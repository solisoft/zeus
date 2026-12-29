# fails: the key -4 is not in the hash at 3:6
let ages: Hash<Int, Int> = {1: 36}
ages[1 - 5] += 1
