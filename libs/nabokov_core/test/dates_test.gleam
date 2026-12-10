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
}

pub fn leap_years_test() {
  let assert True = dates.is_leap_year(2000)
  let assert False = dates.is_leap_year(1900)
  let assert 29 = dates.days_in_month(2024, 2)
}
