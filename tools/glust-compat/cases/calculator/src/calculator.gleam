import gleam/dict.{type Dict}
import gleam/int
import gleam/io
import gleam/list
import gleam/result
import gleam/string

pub type Token {
  Num(Int)
  Name(String)
  Plus
  Minus
  Times
  Slash
  LParen
  RParen
  Let
  Equals
  In
}

pub type Expr {
  Lit(Int)
  Var(String)
  Bin(op: Token, left: Expr, right: Expr)
  Neg(Expr)
  Binding(name: String, value: Expr, body: Expr)
}

pub type CalcError {
  UnexpectedChar(String)
  UnexpectedToken(Token)
  UnexpectedEnd
  Unbound(String)
  DivideByZero
}

fn is_digit(c: String) -> Bool {
  case c {
    "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" -> True
    _ -> False
  }
}

fn is_letter(c: String) -> Bool {
  string.lowercase(c) != string.uppercase(c)
}

fn take_while(text: String, keep: fn(String) -> Bool, acc: String) -> #(String, String) {
  case string.pop_grapheme(text) {
    Ok(#(c, rest)) ->
      case keep(c) {
        True -> take_while(rest, keep, acc <> c)
        False -> #(acc, text)
      }
    Error(Nil) -> #(acc, text)
  }
}

pub fn tokenize(text: String, acc: List(Token)) -> Result(List(Token), CalcError) {
  case text {
    "" -> Ok(list.reverse(acc))
    " " <> rest | "\n" <> rest -> tokenize(rest, acc)
    "+" <> rest -> tokenize(rest, [Plus, ..acc])
    "-" <> rest -> tokenize(rest, [Minus, ..acc])
    "*" <> rest -> tokenize(rest, [Times, ..acc])
    "/" <> rest -> tokenize(rest, [Slash, ..acc])
    "(" <> rest -> tokenize(rest, [LParen, ..acc])
    ")" <> rest -> tokenize(rest, [RParen, ..acc])
    "=" <> rest -> tokenize(rest, [Equals, ..acc])
    _ -> {
      let assert Ok(#(c, _)) = string.pop_grapheme(text)
      case is_digit(c), is_letter(c) {
        True, _ -> {
          let #(digits, rest) = take_while(text, is_digit, "")
          let assert Ok(n) = int.parse(digits)
          tokenize(rest, [Num(n), ..acc])
        }
        _, True -> {
          let #(word, rest) = take_while(text, is_letter, "")
          let token = case word {
            "let" -> Let
            "in" -> In
            _ -> Name(word)
          }
          tokenize(rest, [token, ..acc])
        }
        False, False -> Error(UnexpectedChar(c))
      }
    }
  }
}

// expr := "let" name "=" expr "in" expr | sum
fn parse_expr(tokens: List(Token)) -> Result(#(Expr, List(Token)), CalcError) {
  case tokens {
    [Let, Name(name), Equals, ..rest] -> {
      use #(value, rest) <- result.try(parse_expr(rest))
      case rest {
        [In, ..rest] -> {
          use #(body, rest) <- result.try(parse_expr(rest))
          Ok(#(Binding(name:, value:, body:), rest))
        }
        [token, ..] -> Error(UnexpectedToken(token))
        [] -> Error(UnexpectedEnd)
      }
    }
    _ -> parse_sum(tokens)
  }
}

fn parse_sum(tokens: List(Token)) -> Result(#(Expr, List(Token)), CalcError) {
  use #(left, rest) <- result.try(parse_product(tokens))
  sum_rest(left, rest)
}

fn sum_rest(left: Expr, tokens: List(Token)) -> Result(#(Expr, List(Token)), CalcError) {
  case tokens {
    [Plus as op, ..rest] | [Minus as op, ..rest] -> {
      use #(right, rest) <- result.try(parse_product(rest))
      sum_rest(Bin(op, left, right), rest)
    }
    _ -> Ok(#(left, tokens))
  }
}

fn parse_product(tokens: List(Token)) -> Result(#(Expr, List(Token)), CalcError) {
  use #(left, rest) <- result.try(parse_atom(tokens))
  product_rest(left, rest)
}

fn product_rest(left: Expr, tokens: List(Token)) -> Result(#(Expr, List(Token)), CalcError) {
  case tokens {
    [Times as op, ..rest] | [Slash as op, ..rest] -> {
      use #(right, rest) <- result.try(parse_atom(rest))
      product_rest(Bin(op:, left:, right:), rest)
    }
    _ -> Ok(#(left, tokens))
  }
}

fn parse_atom(tokens: List(Token)) -> Result(#(Expr, List(Token)), CalcError) {
  case tokens {
    [Num(n), ..rest] -> Ok(#(Lit(n), rest))
    [Name(name), ..rest] -> Ok(#(Var(name), rest))
    [Minus, ..rest] ->
      parse_atom(rest) |> result.map(fn(pair) { #(Neg(pair.0), pair.1) })
    [LParen, ..rest] -> {
      use #(inner, rest) <- result.try(parse_expr(rest))
      case rest {
        [RParen, ..rest] -> Ok(#(inner, rest))
        [token, ..] -> Error(UnexpectedToken(token))
        [] -> Error(UnexpectedEnd)
      }
    }
    [token, ..] -> Error(UnexpectedToken(token))
    [] -> Error(UnexpectedEnd)
  }
}

pub fn eval(expr: Expr, env: Dict(String, Int)) -> Result(Int, CalcError) {
  case expr {
    Lit(n) -> Ok(n)
    Var(name) -> dict.get(env, name) |> result.replace_error(Unbound(name))
    Neg(inner) -> eval(inner, env) |> result.map(int.negate)
    Binding(name, value, body) -> {
      use v <- result.try(eval(value, env))
      eval(body, dict.insert(env, name, v))
    }
    Bin(op, left, right) -> {
      use a <- result.try(eval(left, env))
      use b <- result.try(eval(right, env))
      case op, b {
        Plus, _ -> Ok(a + b)
        Minus, _ -> Ok(a - b)
        Times, _ -> Ok(a * b)
        Slash, 0 -> Error(DivideByZero)
        Slash, _ -> Ok(a / b)
        _, _ -> Error(UnexpectedToken(op))
      }
    }
  }
}

pub fn show(expr: Expr) -> String {
  case expr {
    Lit(n) -> int.to_string(n)
    Var(name) -> name
    Neg(inner) -> "-" <> show(inner)
    Binding(name:, value:, body:) ->
      "(let " <> name <> " = " <> show(value) <> " in " <> show(body) <> ")"
    Bin(op:, left:, right:) -> {
      let symbol = case op {
        Plus -> "+"
        Minus -> "-"
        Times -> "*"
        Slash -> "/"
        _ -> "?"
      }
      "(" <> show(left) <> " " <> symbol <> " " <> show(right) <> ")"
    }
  }
}

pub fn run(text: String) -> Result(#(String, Int), CalcError) {
  use tokens <- result.try(tokenize(text, []))
  use #(expr, rest) <- result.try(parse_expr(tokens))
  use <- check_end(rest)
  use value <- result.try(eval(expr, dict.from_list([#("ten", 10)])))
  Ok(#(show(expr), value))
}

fn check_end(rest: List(Token), next: fn() -> Result(a, CalcError)) -> Result(a, CalcError) {
  case rest {
    [] -> next()
    [token, ..] -> Error(UnexpectedToken(token))
  }
}

pub fn main() -> Nil {
  [
    "1 + 2 * 3",
    "(1 + 2) * 3",
    "-4 - -6",
    "let x = 5 in x * x + ten",
    "let a = 2 in let b = a * 3 in b - a",
    "7 / 2",
    "-7 / 2",
    "1 / (2 - 2)",
    "y + 1",
    "1 + ",
    "2 $ 3",
    "(1 + 2",
    "1 2",
    "let = 3",
  ]
  |> list.each(fn(text) {
    case run(text) {
      Ok(#(shown, value)) -> io.println(shown <> " = " <> int.to_string(value))
      Error(error) -> io.println(text <> " -> " <> string.inspect(error))
    }
  })
  let results = list.map(["1", "2 * 2", "x"], run)
  echo result.all(results)
  echo list.length(result.values(results))
  echo result.partition(results).0 |> list.length
  Nil
}
