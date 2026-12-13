// G0.18: float literals in bit array patterns. A 32-bit segment compares
// the literal rounded to 32 bits, as Erlang builds its bytes.
import gleam/io

fn kind(bits: BitArray) -> String {
  case bits {
    <<1.5:float, _:bytes>> -> "one and a half"
    <<0.1:float-size(32)-little>> -> "a tenth, 32 bits"
    <<-2.0:float-little, rest:bytes>> if rest == <<>> -> "minus two, little"
    <<_:float>> -> "another float"
    _ -> "not a float"
  }
}

pub fn main() {
  io.println(kind(<<1.5:float, 7>>))
  io.println(kind(<<0.1:float-size(32)-little>>))
  io.println(kind(<<0.1:float-size(32)>>))
  io.println(kind(<<-2.0:float-little>>))
  io.println(kind(<<2.25:float>>))
  io.println(kind(<<1, 2>>))
}
