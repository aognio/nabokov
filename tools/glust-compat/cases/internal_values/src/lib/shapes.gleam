//// Values marked @internal stay usable from other modules of the package.

@internal
pub type Unit {
  Metre
  Foot
}

@internal
pub const default_unit = Metre

@internal
pub fn to_metres(value: Float, unit: Unit) -> Float {
  case unit {
    Metre -> value
    Foot -> value *. 0.3048
  }
}

@deprecated("use to_metres")
pub fn metres(value: Float) -> Float {
  to_metres(value, default_unit)
}
