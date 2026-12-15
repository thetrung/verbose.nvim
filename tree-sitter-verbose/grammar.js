/// <reference types="tree-sitter-cli/dsl" />
// Tree-sitter grammar for VerBose-Lang v0.18.x

module.exports = grammar({
  name: "verbose",

  extras: $ => [
    /[ \t\r]/,
    $.comment,
    $._line_continuation,
  ],

  word: $ => $.identifier,

  conflicts: $ => [
    [$.primary_expression, $.struct_literal],
    [$.inline_return],
    [$.if_statement],
    [$.generic_type, $.primary_expression],
    [$.type_spec, $.generic_type],
    [$.builtin_type, $.task_type],
    [$.type_spec, $.generic_type, $.fp_param],
    [$.type_spec, $.fp_param],
    [$.funcptr_type],
    [$.positional_struct_init],
    [$.argument, $.array_literal],
    [$.argument, $.parenthesized_expression],
    [$.member_expression, $.with_member_expression],
  ],

  rules: {
    source_file: $ => repeat(choice(
      $._top_level_item,
      $._newline,
    )),

    _newline: _ => /\n/,

    comment: _ => token(seq("'", /[^\n]*/)),

    // Line continuation: a standalone "_" at end of line joins it with the
    // next physical line (VerBose lexer behaviour). Consumed as an extra.
    _line_continuation: _ => /_[ \t\r]*\n/,

    _top_level_item: $ => choice(
      $.include_directive,
      $.structure_declaration,
      $.enum_declaration,
      $.union_declaration,
      $.declare_statement,
      $.extern_block,
      $.function_declaration,
      $.sub_declaration,
      $.operator_declaration,
      $.test_block,
      $._statement,
    ),

    visibility: _ => choice("Public", "Private"),

    // Generic type-parameter list: (Of T, U, ...) — optional after a
    // declaration name (Structure/Union/Function/Sub/Operator).
    generic_params: $ => seq("(", "Of", commaSep1($.identifier), ")"),

    include_directive: $ => seq(
      "Include",
      field("path", $.string_literal),
      $._newline,
    ),

    // --- Structures ---
    structure_declaration: $ => seq(
      optional($.visibility),
      "Structure",
      field("name", $.identifier),
      optional($.generic_params),
      $._newline,
      repeat(choice($.structure_field, $._newline)),
      "End", "Structure",
    ),

    structure_field: $ => seq(
      "Dim",
      commaSep1($.field_declarator),
      $._newline,
    ),

    field_declarator: $ => seq(
      field("name", $.identifier),
      optional($.array_bounds),
      optional(seq("As", field("type", $.type_spec))),
    ),

    // --- Unions (tagged variants) ---
    union_declaration: $ => seq(
      optional($.visibility),
      "Union",
      field("name", $.identifier),
      optional($.generic_params),
      $._newline,
      repeat(choice($.union_variant, $._newline)),
      "End", "Union",
    ),

    union_variant: $ => seq(
      "Case",
      field("name", $.identifier),
      optional(seq("(", optional($.parameter_list), ")")),
      $._newline,
    ),

    // --- Enums ---
    enum_declaration: $ => seq(
      optional($.visibility),
      "Enum",
      field("name", $.identifier),
      $._newline,
      repeat(choice($.enum_member, $._newline)),
      "End", "Enum",
    ),

    enum_member: $ => seq(
      field("name", $.identifier),
      optional(seq("=", field("value", $.expression))),
      $._newline,
    ),

    // --- External C FFI Declare ---
    declare_statement: $ => seq(
      optional($.visibility),
      "Declare",
      choice("Function", "Sub"),
      field("name", $.identifier),
      optional(seq("Alias", field("alias", $.string_literal))),
      "(",
      optional($.parameter_list),
      ")",
      optional(seq("As", field("return_type", $.type_spec))),
      $._newline,
    ),

    // Grouped FFI block (v0.18.0): Declare Extern ... End Declare with up to
    // 256 mixed Function/Sub prototypes, aliased or plain.
    extern_block: $ => seq(
      "Declare",
      "Extern",
      repeat(choice($.extern_prototype, $._newline)),
      "End", "Declare",
    ),

    extern_prototype: $ => seq(
      choice("Function", "Sub"),
      field("name", $.identifier),
      optional(seq("Alias", field("alias", $.string_literal))),
      "(",
      optional($.parameter_list),
      ")",
      optional(seq("As", field("return_type", $.type_spec))),
      $._newline,
    ),

    // --- Functions & Subs ---
    function_declaration: $ => seq(
      optional($.visibility),
      optional("Async"),
      "Function",
      field("name", $.identifier),
      optional($.generic_params),
      "(",
      optional($.parameter_list),
      ")",
      optional(seq("As", field("return_type", $.type_spec))),
      $._newline,
      repeat(choice($._statement, $._newline)),
      "End", "Function",
    ),

    sub_declaration: $ => seq(
      optional($.visibility),
      optional("Async"),
      "Sub",
      field("name", $.identifier),
      optional($.generic_params),
      "(",
      optional($.parameter_list),
      ")",
      $._newline,
      repeat(choice($._statement, $._newline)),
      "End", "Sub",
    ),

    // --- Operator overloading ---
    operator_declaration: $ => seq(
      optional($.visibility),
      "Operator",
      field("op", $.overloadable_operator),
      optional($.generic_params),
      "(",
      optional($.parameter_list),
      ")",
      "As",
      field("return_type", $.type_spec),
      $._newline,
      repeat(choice($._statement, $._newline)),
      "End", "Operator",
    ),

    overloadable_operator: _ => choice(
      "+", "-", "*", "/", "Mod", "&",
      "=", "<>", "<", ">", "<=", ">=",
      "And", "Or", "Xor", "Shl", "Shr", "Not",
    ),

    test_block: $ => seq(
      "Test",
      field("name", $.string_literal),
      $._newline,
      repeat(choice($._statement, $._newline)),
      "End", "Test",
    ),

    parameter_list: $ => commaSep1(choice($.parameter, $.variadic_parameter)),

    variadic_parameter: _ => "...",

    parameter: $ => seq(
      optional("ByRef"),
      field("name", $.identifier),
      optional($.array_bounds),
      optional(seq("As", field("type", $.type_spec))),
    ),

    // --- Static & Dim ---
    static_declaration: $ => seq(
      optional($.visibility),
      optional("Volatile"),
      "Static",
      $.var_decl_list,
      $._newline,
    ),

    dim_statement: $ => seq(
      optional("Volatile"),
      "Dim",
      $.var_decl_list,
      $._newline,
    ),

    // Grouped declarator list: a newline may follow each comma (VerBose skips
    // newlines between declarators of a Dim/Static group).
    var_decl_list: $ => seq(
      $.var_declarator,
      repeat(seq(",", repeat($._newline), $.var_declarator)),
    ),

    // Per-declarator `At addr` (MMIO) may precede the initializer: the
    // language form is `name [(N)] [As T] [At addr] [= init | With (...)]`.
    // The address is a primary_expression (literal/identifier/parenthesized/
    // member) — not a full expression — so `At 0x1000 = 0` does not swallow
    // the `=` as a comparison operator.
    var_declarator: $ => seq(
      field("name", $.identifier),
      optional($.array_bounds),
      optional(choice(
        seq(
          "As", field("type", $.type_spec),
          optional(seq("At", field("address", $.primary_expression))),
          optional(choice(seq("=", field("value", $.expression)), $.with_initializer, $.positional_struct_init)),
        ),
        seq(
          "=", field("value", $.expression),
          optional(seq("As", field("type", $.type_spec), optional(seq("At", field("address", $.primary_expression))))),
        ),
        $.with_initializer,
      )),
    ),

    array_bounds: $ => seq("(", optional($.expression), ")"),

    // Positional struct initializer in a Dim/Static: `Dim x As T(a, b, ...)`.
    // VerBose desugars this to `Dim x As T = T(a, b, ...)`. Newlines are
    // allowed between arguments, as in call argument lists.
    positional_struct_init: $ => seq(
      "(",
      repeat($._newline),
      optional(seq(
        $.expression,
        repeat(seq(optional($._newline), ",", repeat($._newline), $.expression)),
      )),
      repeat($._newline),
      ")",
    ),

    // --- Statements ---
    description_statement: $ => seq(
      "Description",
      field("text", $.string_literal),
      $._newline,
    ),

    _statement: $ => choice(
      $.description_statement,
      $.dim_statement,
      $.static_declaration,
      $.if_statement,
      $.while_statement,
      $.for_statement,
      $.match_statement,
      $.select_statement,
      $.with_statement,
      $.return_statement,
      $.assert_statement,
      $.label_statement,
      $.goto_statement,
      $.break_statement,
      $.continue_statement,
      $.defer_statement,
      $.assignment_statement,
      $.expression_statement,
    ),

    // --- Loop control ---
    break_statement: $ => seq("Break", $._newline),

    continue_statement: $ => seq("Continue", $._newline),

    // --- Deferred cleanup ---
    // Inline form:  Defer <statement>
    // Block form:   Defer <newline> ... End Defer
    defer_statement: $ => choice(
      seq("Defer", $._newline, repeat(choice($._statement, $._newline)), "End", "Defer"),
      seq("Defer", $.defer_inline_body, $._newline),
    ),

    defer_inline_body: $ => $.inline_statement,

    if_statement: $ => choice(
      // Block form: If cond Then <newline> ... [Else ...] End If
      seq(
        "If",
        field("condition", $.expression),
        "Then",
        $._newline,
        repeat(choice($._statement, $._newline)),
        optional(seq(
          "Else",
          $._newline,
          repeat(choice($._statement, $._newline)),
        )),
        "End", "If",
      ),
      // Single-line form: If cond Then stmt [Else stmt] [End If].
      // The trailing End If is optional (new single-line form) but allowed to
      // keep the legacy one-line form `If cond Then stmt [Else stmt] End If`.
      // Newlines may appear before Else and before the trailing End If to keep
      // the legacy `If cond Then stmt <nl> End If` form valid.
      seq(
        "If",
        field("condition", $.expression),
        "Then",
        $.inline_statement,
        optional(seq(
          optional($._newline),
          "Else",
          optional($._newline),
          $.inline_statement,
        )),
        optional(seq(optional($._newline), "End", "If")),
      ),
    ),

    // A statement used as a single-line If body (no trailing newline required).
    // Deliberately excludes Dim/Static: their var_declarator/type_spec are
    // disambiguated by the trailing newline in block form, which would create
    // unresolvable LALR conflicts here.
    inline_statement: $ => choice(
      $.if_statement,
      $.inline_assignment,
      $.inline_expression,
      $.inline_return,
      $.inline_assert,
      $.inline_label,
      $.inline_goto,
      $.inline_description,
    ),

    inline_assignment: $ => prec(1, seq(
      field("left", $.expression),
      "=",
      field("right", $.expression),
    )),

    inline_expression: $ => $.expression,

    inline_return: $ => seq(
      "Return",
      optional($.expression),
    ),

    inline_assert: $ => seq(
      "Assert",
      field("condition", $.expression),
      optional(seq(",", field("message", $.expression))),
    ),

    inline_label: $ => seq(
      "Label",
      field("name", $.identifier),
    ),

    inline_goto: $ => seq(
      "GoTo",
      field("target", $.identifier),
    ),

    inline_description: $ => seq(
      "Description",
      field("text", $.string_literal),
    ),

    while_statement: $ => seq(
      "While",
      field("condition", $.expression),
      optional("Do"),
      $._newline,
      repeat(choice($._statement, $._newline)),
      "End", "While",
    ),

    for_statement: $ => seq(
      "For",
      field("variable", $.identifier),
      "=",
      field("start", $.expression),
      "To",
      field("end", $.expression),
      optional("Do"),
      $._newline,
      repeat(choice($._statement, $._newline)),
      "End", "For",
    ),

    match_statement: $ => seq(
      "Match",
      optional(field("scrutinee", $.expression)),
      "With",
      $._newline,
      repeat($._newline),
      repeat($.match_arm),
      "End", "Match",
    ),

    match_arm: $ => prec.right(seq(
      "Case",
      choice(
        // Wildcard arm: Case _ / Case Else — Then is optional.
        seq(choice("_", "Else"), optional(seq("When", field("guard", $.expression))), optional("Then")),
        // Value arm: Case e1 [, e2 ...] — Then is required.
        seq(commaSep1($.expression), optional(seq("When", field("guard", $.expression))), "Then"),
      ),
      choice(
        $._statement,
        seq($._newline, repeat(choice($._statement, $._newline))),
      ),
    )),

    select_statement: $ => seq(
      "Select", "Case",
      field("scrutinee", $.expression),
      $._newline,
      repeat($._newline),
      repeat($.case_branch),
      "End", "Select",
    ),

    case_branch: $ => prec.right(seq(
      "Case",
      choice("Else", commaSep1($.expression)),
      $._newline,
      repeat(choice($._statement, $._newline)),
    )),

    with_statement: $ => seq(
      "With",
      field("target", $.expression),
      $._newline,
      repeat(choice($._statement, $._newline)),
      "End", "With",
    ),

    return_statement: $ => seq(
      "Return",
      optional($.expression),
      $._newline,
    ),

    assert_statement: $ => seq(
      "Assert",
      field("condition", $.expression),
      optional(seq(",", field("message", $.expression))),
      $._newline,
    ),

    label_statement: $ => seq(
      "Label",
      field("name", $.identifier),
      $._newline,
    ),

    goto_statement: $ => seq(
      "GoTo",
      field("target", $.identifier),
      $._newline,
    ),

    assignment_statement: $ => prec(1, seq(
      field("left", $.expression),
      "=",
      field("right", $.expression),
      $._newline,
    )),

    expression_statement: $ => seq(
      $.expression,
      $._newline,
    ),

    // --- Types ---
    type_spec: $ => choice(
      $.builtin_type,
      $.task_type,
      $.generic_type,
      $.funcptr_type,
      $.identifier,
    ),

    builtin_type: _ => choice(
      "Integer", "Byte", "Short", "Long",
      "UByte", "UShort", "UInt", "ULong",
      "Single", "Double", "Boolean",
      "Pointer", "String", "Arena", "Task",
      "c_int", "c_uint", "c_char", "c_long",
      "c_size_t", "c_ssize_t", "c_void_ptr",
    ),

    task_type: $ => seq("Task", "(", $.type_spec, ")"),

    // Generic type instantiation: Name(Of Arg1, Arg2, ...)
    generic_type: $ => seq(
      field("name", $.identifier),
      "(",
      "Of",
      commaSep1($.type_spec),
      ")",
    ),

    // Function-pointer type: FuncPtr(params) As Ret  /  SubPtr(params)
    funcptr_type: $ => seq(
      field("kind", choice("FuncPtr", "SubPtr")),
      "(",
      optional($.fp_param_list),
      ")",
      optional(seq("As", field("return_type", $.type_spec))),
    ),

    fp_param_list: $ => commaSep1($.fp_param),

    fp_param: $ => seq(
      optional("ByRef"),
      choice(
        // Named: name[(bounds)] [As Type]
        seq(
          field("name", $.identifier),
          optional($.array_bounds),
          optional(seq("As", field("type", $.type_spec))),
        ),
        // Anonymous: Type[(bounds)]
        seq(
          field("type", $.type_spec),
          optional($.array_bounds),
        ),
      ),
    ),

    // --- Expressions ---
    expression: $ => choice(
      $.binary_expression,
      $.unary_expression,
      $.await_expression,
      $.postfix_expression,
      $.primary_expression,
    ),

    unary_expression: $ => prec(9, seq(
      choice("-", "Not"),
      $.expression,
    )),

    await_expression: $ => prec(9, seq(
      "Await",
      $.expression,
    )),

    binary_expression: $ => choice(
      prec.left(1, seq($.expression, "Or", $.expression)),
      prec.left(2, seq($.expression, "Xor", $.expression)),
      prec.left(3, seq($.expression, "And", $.expression)),
      prec.left(4, seq($.expression, choice("=", "<>", "<", ">", "<=", ">="), $.expression)),
      prec.left(5, seq($.expression, choice("Shl", "Shr"), $.expression)),
      prec.left(6, seq($.expression, "&", optional($._newline), $.expression)),
      prec.left(7, seq($.expression, choice("+", "-"), $.expression)),
      prec.left(8, seq($.expression, choice("*", "/", "Mod"), $.expression)),
    ),

    postfix_expression: $ => prec.left(10, choice(
      $.call_expression,
      $.member_expression,
    )),

    call_expression: $ => prec.left(10, seq(
      field("function", $.expression),
      "(",
      repeat($._newline),
      optional(seq(
        $.argument,
        repeat(seq(optional($._newline), ",", repeat($._newline), $.argument)),
      )),
      repeat($._newline),
      ")",
    )),

    argument: $ => seq(
      optional("ByRef"),
      $.expression,
    ),

    member_expression: $ => prec.left(10, seq(
      field("object", $.expression),
      ".",
      field("field", $.identifier),
    )),

    with_member_expression: $ => prec(10, seq(
      ".",
      field("field", $.identifier),
    )),

    primary_expression: $ => choice(
      $.builtin_call,
      $.struct_literal,
      $.generic_type,
      $.funcptr_type,
      $.with_member_expression,
      $.identifier,
      $.integer_literal,
      $.float_literal,
      $.boolean_literal,
      $.nothing_literal,
      $.string_literal,
      $.interpolated_string,
      $.parenthesized_expression,
      $.array_literal,
    ),

    builtin_call: $ => seq(
      field("name", choice(
        "SizeOf", "ArenaAlloc", "HeapAlloc", "HeapRealloc",
        "VolatileLoad", "VolatileStore", "AddressOf",
        "PtrRead", "PtrWrite", "PtrAdd",
        "AtomicLoad", "AtomicStore", "AtomicAdd", "AtomicSub",
        "AtomicExchange", "AtomicCas", "AtomicFence",
      )),
      "(",
      optional(commaSep1($.argument)),
      ")",
    ),

    struct_literal: $ => seq(
      field("type", choice($.identifier, $.generic_type)),
      $.with_initializer,
    ),

    with_initializer: $ => seq(
      "With",
      "(",
      repeat(choice(
        seq($.field_init, optional(",")),
        $._newline,
      )),
      ")",
    ),

    field_init: $ => seq(
      field("name", $.identifier),
      "=",
      field("value", $.expression),
    ),

    parenthesized_expression: $ => seq("(", $.expression, ")"),

    array_literal: $ => seq(
      "(",
      optional(seq($.expression, ",", commaSep1($.expression))),
      ")",
    ),

    // --- Literals ---
    identifier: _ => /[A-Za-z_][A-Za-z0-9_]*/,
    integer_literal: _ => token(choice(/0[xX][0-9a-fA-F]+/, /[0-9]+/)),
    float_literal: _ => token(choice(
      /[0-9]+\.[0-9]+([eE][+-]?[0-9]+)?/,
      /[0-9]+[eE][+-]?[0-9]+/,
    )),
    boolean_literal: _ => choice("True", "False"),
    nothing_literal: _ => "Nothing",

    // A single atomic token: the lexer commits to the whole string at the
    // opening quote. As a multi-token rule, content opening with `'` would be
    // out-matched by the line-comment extra (longest-match wins), turning the
    // rest of the line into a comment and breaking the parse.
    // \uXXXX BMP escapes are part of the string vocabulary (v0.18.0).
    string_literal: _ => token(seq(
      '"',
      repeat(choice(
        /\\u[0-9a-fA-F]{4}/,
        /\\[nrt0"\\]/,
        /[^"\\\n]+/,
      )),
      '"',
    )),

    interpolated_string: $ => seq(
      '$"',
      repeat(choice(
        $.escape_sequence,
        $.escaped_brace,
        $.interpolation,
        /[^"\\{}\n]+/,
      )),
      '"',
    ),

    escaped_brace: _ => choice("{{", "}}"),

    interpolation: $ => seq(
      "{",
      $.expression,
      "}",
    ),

    escape_sequence: _ => token.immediate(choice(
      /\\u[0-9a-fA-F]{4}/,
      /\\[nrt0"\\]/,
    )),
  },
});

function commaSep1(rule) {
  return seq(rule, repeat(seq(",", rule)));
}
