import gleam/bit_array
import gleam/float
import gleam/io
import gleam/string

// G0.18: 16-bit floats and the `native` option in bit arrays. A 16-bit
// float keeps about three digits, rounding ties to even. `native` is the
// machine's own byte order; this case checks it by round trips only.

fn half(x: Float) -> String {
  let bits = <<x:float-size(16)>>
  case bits {
    <<y:float-size(16)>> -> float.to_string(y) <> " " <> bit_array.base16_encode(bits)
    _ -> "no match"
  }
}

fn little_half(bits: BitArray) -> String {
  case bits {
    <<1.5:float-size(16)-little>> -> "one and a half"
    <<y:float-size(16)-little, _:bytes>> -> float.to_string(y)
    _ -> "no finite float"
  }
}

pub fn main() {
  io.println(half(1.0))
  io.println(half(-2.5))
  io.println(half(0.1))
  io.println(half(65504.0))
  io.println(half(1.0e-7))
  io.println(little_half(<<1.5:float-size(16)-little>>))
  io.println(little_half(<<0.25:float-size(16)-little, 9>>))
  io.println(little_half(<<0x00, 0x7C>>))
  io.println(little_half(<<1>>))
  let native = <<258:size(16)-native, 1.5:float-size(32)-native>>
  case native {
    <<n:size(16)-native, f:float-size(32)-native>> ->
      io.println(string.inspect(#(n, f)))
    _ -> io.println("native round trip failed")
  }
}
