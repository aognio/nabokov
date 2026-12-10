import glust_time

pub fn epoch_test() {
  let assert "1970-01-01T00:00:00.000Z" = glust_time.to_rfc3339(0)
  let assert Ok(0) = glust_time.from_rfc3339("1970-01-01T00:00:00Z")
}

pub fn known_date_round_trip_test() {
  let text = "2026-12-10T21:20:00.123Z"
  let assert Ok(ms) = glust_time.from_rfc3339(text)
  let assert 1_796_937_600_123 = ms
  let assert True = glust_time.to_rfc3339(ms) == text
}

pub fn leap_day_and_before_1970_test() {
  let assert Ok(ms) = glust_time.from_rfc3339("2024-02-29T23:59:59.999Z")
  let assert "2024-02-29T23:59:59.999Z" = glust_time.to_rfc3339(ms)
  let assert Ok(-1000) = glust_time.from_rfc3339("1969-12-31T23:59:59Z")
  let assert "1969-12-31T23:59:59.000Z" = glust_time.to_rfc3339(-1000)
}

pub fn offsets_are_converted_to_utc_test() {
  let assert Ok(a) = glust_time.from_rfc3339("2026-12-10T16:20:00-05:00")
  let assert Ok(b) = glust_time.from_rfc3339("2026-12-10T21:20:00Z")
  let assert True = a == b
  let assert Ok(c) = glust_time.from_rfc3339("2026-12-10T21:20:00.5+00:00")
  let assert True = c == b + 500
}

pub fn bad_text_is_an_error_test() {
  let assert Error(Nil) = glust_time.from_rfc3339("2026-02-30T00:00:00Z")
  let assert Error(Nil) = glust_time.from_rfc3339("2026-12-10")
  let assert Error(Nil) = glust_time.from_rfc3339("2026-12-10T25:00:00Z")
  let assert Error(Nil) = glust_time.from_rfc3339("2026-12-10T21:20:00")
  let assert Error(Nil) = glust_time.from_rfc3339("2026-12-10T21:20:00.Z")
}

pub fn now_is_after_2026_test() {
  let assert Ok(start) = glust_time.from_rfc3339("2026-01-01T00:00:00Z")
  let assert True = glust_time.now_ms() > start
  let assert Ok(_) = glust_time.from_rfc3339(glust_time.now_rfc3339())
}
