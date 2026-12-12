import gleam/io
import gleam/string

pub type Reading {
  Reading(sensor: Int, value: Float)
}

fn encode(r: Reading) -> BitArray {
  <<r.sensor:16, r.value:float>>
}

fn decode(b: BitArray) -> Result(Reading, Nil) {
  case b {
    <<sensor:16, value:float>> -> Ok(Reading(sensor, value))
    _ -> Error(Nil)
  }
}

fn little(x: Float) -> BitArray {
  <<x:float-little-size(32)>>
}

pub fn main() {
  let bytes = encode(Reading(7, 21.5))
  echo bytes
  let _ = echo decode(bytes)
  let _ = echo decode(<<0, 1, 2>>)
  echo little(1.5)
  echo <<1.5>>
  echo <<-0.25:32>>
  case little(0.75) {
    <<x:float-size(32)-little>> -> echo x
    _ -> echo -1.0
  }
  case <<0x7F, 0xF0, 0, 0, 0, 0, 0, 0>> {
    <<_:float>> -> io.println("infinity matched")
    _ -> io.println("infinity does not match")
  }
  case <<0x7F, 0xF8, 0, 0, 0, 0, 0, 1, 9>> {
    <<x:float, _:bytes>> -> io.println(string.inspect(x))
    <<_:64, rest:bytes>> -> io.println("nan does not match, rest " <> string.inspect(rest))
    _ -> io.println("no")
  }
}
