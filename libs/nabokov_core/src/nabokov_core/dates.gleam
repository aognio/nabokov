//// Incomplete and uncertain dates (spec section 12).
////
//// Creative work mixes kinds of time: when a note was written, when a
//// historical event happened, when a fictional event happens. All of them can
//// be partial ("2017-11") or uncertain ("between 2016 and 2018"). Nabokov keeps
//// the author's precision and also derives a lower and upper bound so that
//// SQL can filter by range.

import gleam/int
import gleam/order
import gleam/string
import nabokov_core/text

pub type Precision {
  YearPrecision
  MonthPrecision
  DayPrecision
}

pub type CalendarDate {
  CalendarDate(year: Int, month: Int, day: Int, precision: Precision)
}

pub type FuzzyDate {
  On(CalendarDate)
  Around(CalendarDate)
  Between(CalendarDate, CalendarDate)
  Before(CalendarDate)
  After(CalendarDate)
}

/// Accepted forms:
/// `2017`, `2017-11`, `2017-11-18`, `~2017`, `approximately 2017`,
/// `circa 2017`, `2016..2018`, `between 2016 and 2018`, `before 2018-06`,
/// `<2018-06`, `after 2019`, `>2019`.
pub fn parse(input: String) -> Result(FuzzyDate, String) {
  let s = string.lowercase(text.squash_whitespace(input))
  case s {
    "~" <> rest -> parse_one(string.trim(rest)) |> wrap(Around)
    "approximately " <> rest -> parse_one(rest) |> wrap(Around)
    "circa " <> rest -> parse_one(rest) |> wrap(Around)
    "before " <> rest -> parse_one(rest) |> wrap(Before)
    "<" <> rest -> parse_one(string.trim(rest)) |> wrap(Before)
    "after " <> rest -> parse_one(rest) |> wrap(After)
    ">" <> rest -> parse_one(string.trim(rest)) |> wrap(After)
    "between " <> rest ->
      case text.split_once(rest, " and ") {
        Ok(#(a, b)) -> parse_range(a, b)
        Error(_) -> Error("expected 'between X and Y': " <> input)
      }
    _ ->
      case text.split_once(s, "..") {
        Ok(#(a, b)) -> parse_range(a, b)
        Error(_) -> parse_one(s) |> wrap(On)
      }
  }
}

fn wrap(
  result: Result(CalendarDate, String),
  make: fn(CalendarDate) -> FuzzyDate,
) -> Result(FuzzyDate, String) {
  case result {
    Ok(date) -> Ok(make(date))
    Error(e) -> Error(e)
  }
}

fn parse_range(a: String, b: String) -> Result(FuzzyDate, String) {
  case parse_one(string.trim(a)), parse_one(string.trim(b)) {
    Ok(start), Ok(end) ->
      case sortable(lower(start)) <= sortable(lower(end)) {
        True -> Ok(Between(start, end))
        False -> Error("the range ends before it starts: " <> a <> " .. " <> b)
      }
    Error(e), _ -> Error(e)
    _, Error(e) -> Error(e)
  }
}

// String comparison is not available in Glust's stdlib yet, so dates are
// compared as integers of the form YYYYMMDD.
fn sortable(date: CalendarDate) -> Int {
  date.year * 10_000 + date.month * 100 + date.day
}

fn parse_one(s: String) -> Result(CalendarDate, String) {
  case string.split(s, "-") {
    [y] -> year(y) |> then_date(fn(yy) { Ok(CalendarDate(yy, 1, 1, YearPrecision)) })
    [y, m] ->
      year(y)
      |> then_date(fn(yy) {
        case month(m) {
          Ok(mm) -> Ok(CalendarDate(yy, mm, 1, MonthPrecision))
          Error(e) -> Error(e)
        }
      })
    [y, m, d] ->
      year(y)
      |> then_date(fn(yy) {
        case month(m) {
          Ok(mm) ->
            case number(d) {
              Ok(dd) ->
                case dd >= 1 && dd <= days_in_month(yy, mm) {
                  True -> Ok(CalendarDate(yy, mm, dd, DayPrecision))
                  False -> Error("no such day: " <> s)
                }
              Error(_) -> Error("bad day: " <> s)
            }
          Error(e) -> Error(e)
        }
      })
    _ -> Error("not a date: " <> s)
  }
}

fn then_date(
  result: Result(Int, String),
  next: fn(Int) -> Result(CalendarDate, String),
) -> Result(CalendarDate, String) {
  case result {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}

fn year(y: String) -> Result(Int, String) {
  case string.length(y) == 4 && text.is_digits(y) {
    True -> number(y)
    False -> Error("years have four digits: " <> y)
  }
}

fn month(m: String) -> Result(Int, String) {
  case number(m) {
    Ok(mm) if mm >= 1 && mm <= 12 -> Ok(mm)
    _ -> Error("months go from 01 to 12: " <> m)
  }
}

fn number(s: String) -> Result(Int, String) {
  case text.is_digits(s) {
    True ->
      case int.parse(s) {
        Ok(n) -> Ok(n)
        Error(_) -> Error("not a number: " <> s)
      }
    False -> Error("not a number: " <> s)
  }
}

pub fn is_leap_year(y: Int) -> Bool {
  { y % 4 == 0 && y % 100 != 0 } || y % 400 == 0
}

pub fn days_in_month(y: Int, m: Int) -> Int {
  case m {
    2 ->
      case is_leap_year(y) {
        True -> 29
        False -> 28
      }
    4 | 6 | 9 | 11 -> 30
    _ -> 31
  }
}

/// First day the date can mean.
pub fn lower(date: CalendarDate) -> CalendarDate {
  CalendarDate(..date, precision: DayPrecision)
}

/// Last day the date can mean.
pub fn upper(date: CalendarDate) -> CalendarDate {
  case date.precision {
    YearPrecision -> CalendarDate(date.year, 12, 31, DayPrecision)
    MonthPrecision ->
      CalendarDate(date.year, date.month, days_in_month(date.year, date.month), DayPrecision)
    DayPrecision -> date
  }
}

/// Inclusive `YYYY-MM-DD` bounds for range queries. An open side is empty.
pub fn bounds(date: FuzzyDate) -> #(String, String) {
  case date {
    On(d) -> #(iso(lower(d)), iso(upper(d)))
    Around(d) -> #(iso(lower(d)), iso(upper(d)))
    Between(a, b) -> #(iso(lower(a)), iso(upper(b)))
    Before(d) -> #("", iso(lower(d)))
    After(d) -> #(iso(upper(d)), "")
  }
}

/// Canonical text form, stable for storage: `2017-11`, `~2017`,
/// `2016..2018`, `<2018-06`, `>2019`.
pub fn to_code(date: FuzzyDate) -> String {
  case date {
    On(d) -> show(d)
    Around(d) -> "~" <> show(d)
    Between(a, b) -> show(a) <> ".." <> show(b)
    Before(d) -> "<" <> show(d)
    After(d) -> ">" <> show(d)
  }
}

/// Human wording for CLI output.
pub fn describe(date: FuzzyDate) -> String {
  case date {
    On(d) -> show(d)
    Around(d) -> "approximately " <> show(d)
    Between(a, b) -> "between " <> show(a) <> " and " <> show(b)
    Before(d) -> "before " <> show(d)
    After(d) -> "after " <> show(d)
  }
}

fn show(d: CalendarDate) -> String {
  let y = int.to_string(d.year)
  let m = text.pad_left(int.to_string(d.month), 2, "0")
  let dd = text.pad_left(int.to_string(d.day), 2, "0")
  case d.precision {
    YearPrecision -> y
    MonthPrecision -> y <> "-" <> m
    DayPrecision -> y <> "-" <> m <> "-" <> dd
  }
}

fn iso(d: CalendarDate) -> String {
  show(CalendarDate(..d, precision: DayPrecision))
}

/// Whether two dates can mean the same day (FR-MET-007). Uses the bounds,
/// so `2017` overlaps `2017-11-18`, `~2017` and `2016..2018`, not `2019`.
pub fn overlaps(a: FuzzyDate, b: FuzzyDate) -> Bool {
  let #(a_low, a_high) = bounds(a)
  let #(b_low, b_high) = bounds(b)
  not_after(a_low, b_high) && not_after(b_low, a_high)
}

/// `low <= high` for ISO day strings, where "" is an open side.
fn not_after(low: String, high: String) -> Bool {
  low == "" || high == "" || string.compare(low, high) != order.Gt
}
