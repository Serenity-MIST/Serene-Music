# queue

In-memory play queue: `serene_queue::Queue` implements `serene_types::traits::QueueEngine`. No I/O; methods are sync and use a `parking_lot::Mutex` inside. Build step A7.

## Constructors

- `Queue::new()` (also `Default`): empty queue, shuffle seeds from the OS.
- `Queue::with_seed(seed)`: same, but the first shuffle seeds are fixed (tests).

## Behaviour

- `state()` returns a `QueueState`; `restore()` on a fresh `Queue` (also through JSON) gives the same items, index, position, history, shuffle, seed, repeat and `original_order`. Later reshuffles continue from the saved `shuffle_seed`, so they match too. Every mutation bumps `updated_at`.
- Item `uid`s are fresh UUIDv7 strings, so they stay unique after restore and any later insert.
- Origins: `Context` (from `set_queue`), `PlayNext`, `User` ("add to queue"), `Radio`.
  - `play_next` goes right after the current song and after earlier `PlayNext` items (so before `User` items).
  - `add_to_queue` goes after the last `PlayNext`/`User` item, before the rest of the context.
  - `append_radio` goes at the very end.
  - On an empty queue the first added song becomes current.
- Shuffle:
  - `set_queue(.., shuffle = true)`: the start song is current (index 0), the rest is shuffled with a stored seed (`rand` `StdRng`).
  - `set_shuffle(true)`: the current song and everything before it stay put; upcoming user items keep their order and play first, then the rest of the context is shuffled, then radio. A song never repeats until all have played.
  - `set_shuffle(false)`: context items go back to `original_order` (held for context items only; empty when off), the current song stays current, upcoming user/radio items stay upcoming.
  - Repeat All wrap with shuffle on: a new round is reshuffled with a new seed and does not start with the song just played (when there is more than one). User-added items already used are dropped at a wrap (also without shuffle). `peek_next` returns `None` at the end of a shuffled repeat-all queue because the next round does not exist yet.
- Repeat: `One` makes `next()` return the same song (`skip_next()` still moves on). `All` wraps. `Off` returns `None` at the end and the index stays on the last song.
- `previous(position_ms)`: more than 3000 restarts the current song; otherwise goes back one; at the start it restarts the current song. Position resets to 0.
- `remove(uid)` of the current song makes the next one current (the previous one if it was last). `move_item` keeps the current song current. `clear_upcoming` drops everything after the current song.
- `set_queue`: an out-of-range `start_index` becomes 0; an empty list gives an empty queue.

## History rule

A song's track id goes into `history` when it is left by `next` (including repeat one, and finishing the last song with repeat off, recorded once), `skip_next`, or `skip_to` a different index. `previous` and restarting the same song record nothing. Most recent last in `state.history`, capped at 100; `history(limit)` returns most recent first.
