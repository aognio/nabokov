import gleam/int
import gleam/list
import gleam/string
import nabokov_core/diff.{Added, Removed, Same}

// Synthetic demo text only.

fn old_side(d) {
  list.filter_map(d, fn(l) {
    case l {
      Same(s) | Removed(s) -> Ok(s)
      Added(_) -> Error(Nil)
    }
  })
}

fn new_side(d) {
  list.filter_map(d, fn(l) {
    case l {
      Same(s) | Added(s) -> Ok(s)
      Removed(_) -> Error(Nil)
    }
  })
}

pub fn lines_ignore_a_final_newline_test() {
  let assert [] = diff.lines("")
  let assert ["a"] = diff.lines("a\n")
  let assert ["a", ""] = diff.lines("a\n\n")
  let assert ["a", "b"] = diff.lines("a\nb")
}

pub fn same_text_has_no_changes_test() {
  let assert Ok(d) = diff.compare("one\ntwo\n", "one\ntwo")
  let assert False = diff.changed(d)
  let assert "" = diff.unified(d, "a", "b", 3)
}

pub fn one_changed_line_test() {
  let assert Ok(d) = diff.compare("The lamp fails.\nThe keeper climbs.\nGulls.", "The lamp fails.\nThe keeper waits.\nGulls.")
  let assert [Same("The lamp fails."), Removed("The keeper climbs."), Added("The keeper waits."), Same("Gulls.")] = d
  let assert #(1, 1) = diff.counts(d)
}

pub fn from_and_to_empty_test() {
  let assert Ok([Added("a"), Added("b")]) = diff.compare("", "a\nb")
  let assert Ok([Removed("a"), Removed("b")]) = diff.compare("a\nb", "")
  let assert Ok([]) = diff.compare("", "")
}

pub fn the_diff_rebuilds_both_texts_and_is_short_test() {
  // Many pairs of texts built from a small alphabet of lines: both sides
  // always come back, and the edit count is never more than the lines that
  // are not in a common subsequence (checked against a slow LCS).
  list.each(list.range(0, 199), fn(seed) {
    let a = words(seed, 7)
    let b = words(seed * 31 + 7, 9)
    let assert Ok(d) = diff.compare(string.join(a, "\n"), string.join(b, "\n"))
    let assert True = old_side(d) == a
    let assert True = new_side(d) == b
    let #(added, removed) = diff.counts(d)
    let common = lcs(a, b)
    let assert True = added == list.length(b) - common
    let assert True = removed == list.length(a) - common
  })
}

fn words(seed: Int, size: Int) -> List(String) {
  let count = seed % size
  list.map(list.range(1, count), fn(i) {
    case { seed * 7 + i * 13 } % 4 {
      0 -> "gull"
      1 -> "lamp"
      2 -> "ledger"
      _ -> "tide"
    }
  })
  |> list.filter(fn(_) { count > 0 })
}

fn lcs(a: List(String), b: List(String)) -> Int {
  case a, b {
    [], _ | _, [] -> 0
    [x, ..ra], [y, ..rb] if x == y -> 1 + lcs(ra, rb)
    [_, ..ra], [_, ..rb] -> int.max(lcs(ra, b), lcs(a, rb))
  }
}

pub fn unified_matches_gnu_diff_test() {
  // The expected texts are what `diff -u` prints for the same files.
  let old = string.join(list.map(list.range(1, 12), int.to_string), "\n")
  let new = string.replace(old, "\n6\n", "\nsix\n")
  let assert Ok(d) = diff.compare(old, new <> "\n13")
  let assert "--- old\n+++ new\n@@ -3,10 +3,11 @@\n 3\n 4\n 5\n-6\n+six\n 7\n 8\n 9\n 10\n 11\n 12\n+13\n" =
    diff.unified(d, "old", "new", 3)
  let old = string.join(list.map(list.range(1, 20), int.to_string), "\n")
  let new = string.replace(string.replace(old, "\n2\n", "\ntwo\n"), "\n18\n", "\n")
  let assert Ok(d) = diff.compare(old, new)
  let assert "--- old\n+++ new\n@@ -1,5 +1,5 @@\n 1\n-2\n+two\n 3\n 4\n 5\n@@ -15,6 +15,5 @@\n 15\n 16\n 17\n-18\n 19\n 20\n" =
    diff.unified(d, "old", "new", 3)
}

pub fn too_long_texts_are_refused_test() {
  let big = string.repeat("x\n", diff.max_lines + 1)
  let assert Error(message) = diff.compare(big, "x")
  let assert True = string.contains(message, "too long to compare")
}

pub fn long_texts_with_scattered_changes_test() {
  // 1,200 lines with every tenth line changed: too big for Myers alone, so
  // the diff splits at unique lines. Both sides come back and only the
  // changed lines are reported.
  let old = list.map(list.range(1, 1200), fn(i) { "line " <> int.to_string(i) })
  let new =
    list.map(list.range(1, 1200), fn(i) {
      case i % 10 {
        0 -> "changed " <> int.to_string(i)
        _ -> "line " <> int.to_string(i)
      }
    })
  let assert Ok(d) = diff.compare(string.join(old, "\n"), string.join(new, "\n"))
  let assert True = old_side(d) == old
  let assert True = new_side(d) == new
  let assert #(120, 120) = diff.counts(d)
}

pub fn a_moved_block_keeps_the_longest_run_test() {
  // The first 300 lines move to the end. The longer run (lines 301 to 700)
  // stays unchanged; the moved block shows as removed and added.
  let lines = list.map(list.range(1, 700), fn(i) { "l" <> int.to_string(i) })
  let moved = list.append(list.drop(lines, 300), list.take(lines, 300))
  let assert Ok(d) = diff.compare(string.join(lines, "\n"), string.join(moved, "\n"))
  let assert True = old_side(d) == lines
  let assert True = new_side(d) == moved
  let assert #(300, 300) = diff.counts(d)
}

pub fn long_texts_with_no_unique_lines_test() {
  // Nothing to split at: the changed part is shown as removed, then added,
  // and both sides still come back.
  let old = list.repeat("same", 300) |> list.append(list.repeat("x", 300))
  let new = list.repeat("same", 299) |> list.append(list.repeat("y", 301))
  let assert Ok(d) = diff.compare(string.join(old, "\n"), string.join(new, "\n"))
  let assert True = old_side(d) == old
  let assert True = new_side(d) == new
}
