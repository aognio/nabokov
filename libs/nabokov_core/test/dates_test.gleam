import nabokov_core/dates.{
  After, Around, Before, Between, CalendarDate, DayPrecision, MonthPrecision,
  On, YearPrecision,
}

pub fn plain_year_test() {
  let assert Ok(On(CalendarDate(2017, _, _, YearPrecision))) = dates.parse("2017")
}

pub fn month_and_day_test() {
  let assert Ok(On(CalendarDate(2017, 11, _, MonthPrecision))) =
    dates.parse("2017-11")
  let assert Ok(On(CalendarDate(2017, 11, 18, DayPrecision))) =
    dates.parse("2017-11-18")
}

pub fn approximate_forms_test() {
  let assert Ok(Around(_)) = dates.parse("~2017")
  let assert Ok(Around(_)) = dates.parse("Approximately  2017")
  let assert Ok(Around(_)) = dates.parse("circa 2017")
}

pub fn ranges_and_bounds_test() {
  let assert Ok(Between(_, _) as d) = dates.parse("between 2016 and 2018")
  let assert "2016..2018" = dates.to_code(d)
  let assert #("2016-01-01", "2018-12-31") = dates.bounds(d)
  let assert Ok(Before(_)) = dates.parse("<2018-06")
  let assert Ok(After(_) as a) = dates.parse("after 2019")
  let assert ">2019" = dates.to_code(a)
}

pub fn codes_round_trip_test() {
  let assert Ok(d) = dates.parse("~2017-11")
  let assert Ok(again) = dates.parse(dates.to_code(d))
  let assert True = d == again
}

pub fn bad_dates_are_rejected_test() {
  let assert Error(_) = dates.parse("2017-13")
  let assert Error(_) = dates.parse("2019-02-29")
  let assert Error(_) = dates.parse("someday")
  // June, September and November have 30 days. Glust dropped the `6 | 9 |
  // 11` alternatives of `days_in_month` before patch 0025, so these passed.
  let assert Error(_) = dates.parse("2017-06-31")
  let assert Error(_) = dates.parse("2017-09-31")
  let assert Error(_) = dates.parse("2017-11-31")
  let assert Ok(_) = dates.parse("2017-04-30")
  let assert Ok(june) = dates.parse("2017-06")
  let assert #("2017-06-01", "2017-06-30") = dates.bounds(june)
}

pub fn leap_years_test() {
  let assert True = dates.is_leap_year(2000)
  let assert False = dates.is_leap_year(1900)
  let assert 29 = dates.days_in_month(2024, 2)
}

fn date(text: String) {
  let assert Ok(d) = dates.parse(text)
  d
}

/// The acceptance test of FR-MET-007.
pub fn year_overlaps_requirement_test() {
  let year = date("2017")
  let assert True = dates.overlaps(date("2017-11-18"), year)
  let assert True = dates.overlaps(date("~2017"), year)
  let assert True = dates.overlaps(date("2016..2018"), year)
  let assert False = dates.overlaps(date("2019"), year)
}

pub fn open_ranges_overlap_test() {
  let assert True = dates.overlaps(date("before 2018-06"), date("2017"))
  let assert False = dates.overlaps(date("before 2018-06"), date("2019"))
  let assert True = dates.overlaps(date("after 2019"), date("2020-01"))
  let assert False = dates.overlaps(date("after 2019"), date("2019-06"))
  // Bounds are inclusive, so an open range touches its boundary day:
  // "after 2019" starts on 2019-12-31. Kept on purpose; dates are fuzzy.
  let assert True = dates.overlaps(date("after 2019"), date("2019-12-31"))
}

/// FR-MET-006: every refusal named in the requirement.
pub fn every_refusal_test() {
  let assert Error(_) = dates.parse("2017-02-30")
  let assert Error(_) = dates.parse("2017-13")
  let assert Error(_) = dates.parse("2017-00")
  let assert Error(_) = dates.parse("2018..2016")
  let assert Error(_) = dates.parse("between 2018 and 2016")
  let assert Error(_) = dates.parse("")
}

/// FR-MET-006: each form parses and prints back the same.
pub fn every_form_round_trips_test() {
  let assert "2017" = dates.to_code(date("2017"))
  let assert "2017-11" = dates.to_code(date("2017-11"))
  let assert "2017-11-18" = dates.to_code(date("2017-11-18"))
  let assert "~2017" = dates.to_code(date("~2017"))
  let assert "2016..2018" = dates.to_code(date("2016..2018"))
  let assert "<2018-06" = dates.to_code(date("before 2018-06"))
  let assert ">2019" = dates.to_code(date("after 2019"))
  let assert "~2017" = dates.to_code(date(dates.to_code(date("approximately 2017"))))
}
