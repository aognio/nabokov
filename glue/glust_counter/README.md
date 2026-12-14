# glust_counter

Named counters that live as long as the process. Rust standard library only.

```gleam
glust_counter.next("ids")     // 1, then 2, 3, ...
glust_counter.current("ids")  // the last value next gave, or 0
```

Nabokov uses it for its test clock (`apps/nabokov/src/nabokov/ports.gleam`),
which must tick forward on every read although Gleam values never change.
Counters are per thread; a Glust program runs on one.
