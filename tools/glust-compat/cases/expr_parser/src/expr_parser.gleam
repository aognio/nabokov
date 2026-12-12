import gleam/int
import gleam/io
import gleam/list
import gleam/result
import gleam/string

pub type Token {
  Num(Int)
  Plus
  Minus
  Star
  Slash
  LParen
  RParen
}

pub type Expr {
  Lit(Int)
  Neg(Expr)
  Bin(op: String, left: Expr, right: Expr)
}

pub type Error {
  UnexpectedChar(String)
  UnexpectedEnd
  UnexpectedToken(Token)
  DivisionByZero
}

fn tokenize(src: String) -> Result(List(Token), Error) {
  do_tokenize(string.to_graphemes(src), [])
}

fn do_tokenize(cs: List(String), acc: List(Token)) -> Result(List(Token), Error) {
  case cs {
    [] -> Ok(list.reverse(acc))
    [" ", ..rest] -> do_tokenize(rest, acc)
    ["+", ..rest] -> do_tokenize(rest, [Plus, ..acc])
    ["-", ..rest] -> do_tokenize(rest, [Minus, ..acc])
    ["*", ..rest] -> do_tokenize(rest, [Star, ..acc])
    ["/", ..rest] -> do_tokenize(rest, [Slash, ..acc])
    ["(", ..rest] -> do_tokenize(rest, [LParen, ..acc])
    [")", ..rest] -> do_tokenize(rest, [RParen, ..acc])
    [c, ..rest] ->
      case int.parse(c) {
        Ok(d) -> {
          let #(n, rest) = digits(rest, d)
          do_tokenize(rest, [Num(n), ..acc])
        }
        Error(_) -> Error(UnexpectedChar(c))
      }
  }
}

fn digits(cs: List(String), n: Int) -> #(Int, List(String)) {
  case cs {
    [c, ..rest] ->
      case int.parse(c) {
        Ok(d) -> digits(rest, n * 10 + d)
        Error(_) -> #(n, cs)
      }
    [] -> #(n, cs)
  }
}

// expr := term (("+" | "-") term)*
fn expr(ts: List(Token)) -> Result(#(Expr, List(Token)), Error) {
  use #(left, rest) <- result.try(term(ts))
  expr_loop(left, rest)
}

fn expr_loop(left: Expr, ts: List(Token)) -> Result(#(Expr, List(Token)), Error) {
  case ts {
    [Plus, ..rest] -> {
      use #(right, rest) <- result.try(term(rest))
      expr_loop(Bin("+", left, right), rest)
    }
    [Minus, ..rest] -> {
      use #(right, rest) <- result.try(term(rest))
      expr_loop(Bin("-", left, right), rest)
    }
    _ -> Ok(#(left, ts))
  }
}

fn term(ts: List(Token)) -> Result(#(Expr, List(Token)), Error) {
  use #(left, rest) <- result.try(factor(ts))
  term_loop(left, rest)
}

fn term_loop(left: Expr, ts: List(Token)) -> Result(#(Expr, List(Token)), Error) {
  case ts {
    [Star as op, ..rest] | [Slash as op, ..rest] -> {
      use #(right, rest) <- result.try(factor(rest))
      let name = case op {
        Star -> "*"
        _ -> "/"
      }
      term_loop(Bin(name, left, right), rest)
    }
    _ -> Ok(#(left, ts))
  }
}

fn factor(ts: List(Token)) -> Result(#(Expr, List(Token)), Error) {
  case ts {
    [Num(n), ..rest] -> Ok(#(Lit(n), rest))
    [Minus, ..rest] ->
      factor(rest) |> result.map(fn(p) { #(Neg(p.0), p.1) })
    [LParen, ..rest] -> {
      use #(inner, rest) <- result.try(expr(rest))
      case rest {
        [RParen, ..rest] -> Ok(#(inner, rest))
        [t, ..] -> Error(UnexpectedToken(t))
        [] -> Error(UnexpectedEnd)
      }
    }
    [t, ..] -> Error(UnexpectedToken(t))
    [] -> Error(UnexpectedEnd)
  }
}

fn parse(src: String) -> Result(Expr, Error) {
  use ts <- result.try(tokenize(src))
  use #(e, rest) <- result.try(expr(ts))
  case rest {
    [] -> Ok(e)
    [t, ..] -> Error(UnexpectedToken(t))
  }
}

fn eval(e: Expr) -> Result(Int, Error) {
  case e {
    Lit(n) -> Ok(n)
    Neg(inner) -> result.map(eval(inner), int.negate)
    Bin(op, l, r) -> {
      use a <- result.try(eval(l))
      use b <- result.try(eval(r))
      case op {
        "+" -> Ok(a + b)
        "-" -> Ok(a - b)
        "*" -> Ok(a * b)
        _ if b == 0 -> Error(DivisionByZero)
        _ -> Ok(a / b)
      }
    }
  }
}

fn show(e: Expr) -> String {
  case e {
    Lit(n) -> int.to_string(n)
    Neg(inner) -> "(-" <> show(inner) <> ")"
    Bin(op:, left:, right:) -> "(" <> show(left) <> " " <> op <> " " <> show(right) <> ")"
  }
}

pub fn main() {
  let inputs = [
    "1 + 2 * 3", "(1 + 2) * 3", "10 / 3 - -4", "2 * (3 + 4) * 5",
    "7 / (2 - 2)", "1 +", "3 $ 4", "(1 + 2", "1 2", "-(-(5))", "100 - 1 - 1",
    "-7 / 2",
  ]
  list.each(inputs, fn(src) {
    case parse(src) {
      Ok(e) ->
        case eval(e) {
          Ok(v) -> io.println(src <> " => " <> show(e) <> " = " <> int.to_string(v))
          Error(err) -> io.println(src <> " => " <> show(e) <> " fails: " <> string.inspect(err))
        }
      Error(err) -> io.println(src <> " does not parse: " <> string.inspect(err))
    }
  })
  echo tokenize("12*(3+45)")
  echo parse("2*3")
}
