-- Headless Neovim verification suite for verbose.nvim
-- Run via: nvim --headless -u NONE -c "set rtp+=." -l tests/run_tests.lua

vim.opt.rtp:prepend(vim.fn.getcwd())

local passed = 0
local failed = 0

local function check(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("[PASS] " .. name)
  else
    failed = failed + 1
    print("[FAIL] " .. name .. ": " .. tostring(err))
  end
end

local verbose = require("verbose")
local index = require("verbose.index")
local lsp = require("verbose.lsp")
local installer = require("verbose.installer")

verbose.setup({
  diagnostics = { enabled = false },
})

check("Filetype detection registers .vb -> verbose", function()
  dofile("ftdetect/verbose.lua")
  local ft = vim.filetype.match({ filename = "hello.vb" })
  assert(ft == "verbose", "expected filetype verbose, got " .. tostring(ft))
end)

check("Tree-sitter parser loads and parses VerBose-Lang cleanly", function()
  local parser_path = vim.fs.joinpath(vim.fn.getcwd(), "parser", "verbose.so")
  assert(vim.fn.filereadable(parser_path) == 1, "parser/verbose.so missing")
  vim.treesitter.language.add("verbose", { path = parser_path })
  local sample = [[
Include "raylib.vb"

Public Structure Vec2
  Dim x, y As Single
End Structure

Public Function Add(a, b As Integer) As Integer
  Dim msg As String = $"sum={a + b}"
  Match a With
    Case 0 Then Return b
    Case _ Then Return a + b
  End Match
End Function
]]
  local parser = vim.treesitter.get_string_parser(sample, "verbose")
  local tree = parser:parse()[1]
  local root = tree:root()
  assert(not root:has_error(), "Tree-sitter reported syntax errors: " .. root:sexpr())
end)

check("All Tree-sitter queries (highlights, locals, folds, indents) compile cleanly", function()
  for _, qname in ipairs({ "highlights", "locals", "folds", "indents" }) do
    local q = vim.treesitter.query.get("verbose", qname)
    assert(q ~= nil, qname .. " query failed to load")
  end
end)

check("Description doc-comments are parsed and shown on hover", function()
  vim.treesitter.language.add("verbose", { path = vim.fs.joinpath(vim.fn.getcwd(), "parser", "verbose.so") })

  -- 1. Grammar parses Description statements (top-level and in-block) without errors
  local sample = [[
Description "Adds two integers together"
Public Function AddTwo(a As Integer, b As Integer) As Integer
  Description "Local loop variable"
  Dim i As Integer = 0
  Return a + b
End Function
]]
  local parser = vim.treesitter.get_string_parser(sample, "verbose")
  local root = parser:parse()[1]:root()
  assert(not root:has_error(), "Tree-sitter reported syntax errors for Description: " .. root:sexpr())

  -- 2. Index captures Description into doc; hover shows it for functions & statics
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  vim.fn.writefile({
    'Description "Adds two integers together"',
    'Public Function AddTwo(a As Integer, b As Integer) As Integer',
    '  Return a + b',
    'End Function',
    'Description "The global counter of increments"',
    'Public Static g_incCount = 0 As Integer',
  }, tmp .. "/desc.vb")

  index.clear_cache()
  local path = tmp .. "/desc.vb"
  local graph = index.collect_graph(path, nil)
  assert(graph.functions["AddTwo"] ~= nil, "AddTwo not indexed")
  assert(graph.functions["AddTwo"].doc == "Adds two integers together",
    "Expected doc on AddTwo, got " .. tostring(graph.functions["AddTwo"].doc))
  assert(graph.statics["g_incCount"] ~= nil, "g_incCount not indexed")
  assert(graph.statics["g_incCount"].doc == "The global counter of increments",
    "Expected doc on g_incCount, got " .. tostring(graph.statics["g_incCount"].doc))

  local uri = vim.uri_from_fname(path)
  -- hover on `AddTwo` (line index 1, col 16)
  local hov = lsp.compute_hover(uri, 1, 16)
  assert(hov ~= nil and hov.contents.value:find("Adds two integers together", 1, true),
    "Expected Description text in hover for AddTwo")
  -- hover on `g_incCount` (line index 5, col 15)
  local hov2 = lsp.compute_hover(uri, 5, 15)
  assert(hov2 ~= nil and hov2.contents.value:find("The global counter of increments", 1, true),
    "Expected Description text in hover for g_incCount")

  vim.fn.delete(tmp, "rf")
end)

check("Recursive Include graph cache indexes multi-file project", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp .. "/src", "p")
  vim.fn.writefile({
    "Public Structure Hero",
    "  Dim hp, mp As Integer",
    "  Dim name As String",
    "End Structure",
    "Public Enum HeroClass",
    "  CLASS_MAGE = 0",
    "  CLASS_KNIGHT = 1",
    "End Enum",
    "' Heals a hero by amount",
    "Public Sub HealHero(ByRef h As Hero, amount As Integer)",
    "  h.hp = h.hp + amount",
    "End Sub",
  }, tmp .. "/src/hero.vb")

  local main_path = tmp .. "/main.vb"
  local main_lines = {
    'Include "hero.vb"',
    "Public Function main() As Integer",
    "  Dim player As Hero",
    "  player.",
    "  Dim cls As Integer = HeroClass.",
    "  With player",
    "    .",
    "  End With",
    "  HealHero(ByRef player, 10)",
    "  Return 0",
    "End Function",
  }
  vim.fn.writefile(main_lines, main_path)

  index.clear_cache()
  local graph = index.collect_graph(main_path, main_lines)
  assert(graph.structs["Hero"] ~= nil, "Hero struct not indexed from Include")
  assert(graph.enums["HeroClass"] ~= nil, "HeroClass enum not indexed from Include")
  assert(graph.functions["HealHero"] ~= nil, "HealHero sub not indexed from Include")
  local n = index.cache_stats()
  assert(n >= 2, "Expected >=2 cached files, got " .. tostring(n))

  local uri = vim.uri_from_fname(main_path)

  -- Struct field completion on `player.`
  local fitems = lsp.compute_completions(uri, 3, #"  player.")
  local has_hp = false
  for _, it in ipairs(fitems) do
    if it.label == "hp" then has_hp = true end
  end
  assert(has_hp, "Expected struct field 'hp' completion on player.")

  -- Enum member completion on `HeroClass.`
  local eitems = lsp.compute_completions(uri, 4, #"  Dim cls As Integer = HeroClass.")
  local has_mage = false
  for _, it in ipairs(eitems) do
    if it.label == "CLASS_MAGE" then has_mage = true end
  end
  assert(has_mage, "Expected enum member 'CLASS_MAGE' completion on HeroClass.")

  -- With-block `.field` completion inside `With player`
  local witems = lsp.compute_completions(uri, 6, #"    .")
  local has_mp = false
  for _, it in ipairs(witems) do
    if it.label == "mp" then has_mp = true end
  end
  assert(has_mp, "Expected With-block field 'mp' completion on bare '.'")

  -- Cross-file go-to-definition on `HealHero`
  local def = lsp.compute_definition(uri, 8, 4)
  assert(def ~= nil and def.uri:find("hero.vb", 1, true), "Expected definition in hero.vb")

  -- Cross-file hover on `HealHero`
  local hov = lsp.compute_hover(uri, 8, 4)
  assert(hov ~= nil and hov.contents.value:find("Heals a hero", 1, true), "Expected doc comment in hover")

  -- Signature help inside `HealHero(ByRef player, `
  local sig = lsp.compute_signature_help(uri, 8, #"  HealHero(ByRef player, ")
  assert(sig ~= nil and sig.activeParameter == 1, "Expected signatureHelp activeParameter=1")

  vim.fn.delete(tmp, "rf")
end)

check("verbose.toml entry roots the symbol graph across leaf files", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp .. "/src", "p")
  vim.fn.writefile({
    "Public Structure Point",
    "  Dim x, y As Integer",
    "End Structure",
  }, tmp .. "/src/point.vb")
  vim.fn.writefile({
    'Include "point.vb"',
    "Public Function make() As Integer",
    "  Dim p As Point",
    "  Return 0",
    "End Function",
  }, tmp .. "/main.vb")
  vim.fn.writefile({
    'entry = "main.vb"',
  }, tmp .. "/verbose.toml")

  index.clear_cache()

  -- find_entry resolves the entry from verbose.toml
  local entry = index.find_entry(tmp .. "/src/point.vb")
  assert(entry == vim.fs.joinpath(tmp, "main.vb"),
    "Expected find_entry to return main.vb, got " .. tostring(entry))

  -- Open the leaf file (point.vb, no includes). The entry's symbols should still
  -- be visible because the graph is rooted at the project entry, not the leaf.
  local graph = index.collect_graph(tmp .. "/src/point.vb")
  assert(graph.functions["make"] ~= nil, "Expected entry function 'make' visible from leaf file")
  assert(graph.structs["Point"] ~= nil, "Expected struct 'Point' visible from leaf file")

  vim.fn.delete(tmp, "rf")
end)

check("Installer resolves platform asset & download URL for latest VerBose release", function()
  local asset, bin = installer.platform_asset()
  assert(asset ~= "" and bin ~= "", "Empty platform asset")
  local url = installer.download_url("latest")
  assert(url:find("https://github.com/thetrung/verbose-lang/releases/latest/download/", 1, true), "Unexpected URL: " .. url)
end)

check("Nested types, nested With, inline With(...), lexical blocks, Task(T), and field gd/hover", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp .. "/src", "p")
  vim.fn.writefile({
    "Public Structure Vec3",
    "  Dim x,",
    "      y,",
    "      z As Single",
    "End Structure",
    "Public Structure Transform",
    "  Dim pos, vel As Vec3",
    "End Structure",
    "Public Structure Ship",
    "  Dim tf As Transform",
    "  Dim shield As Integer",
    "End Structure",
  }, tmp .. "/src/world.vb")

  local main_path = tmp .. "/nested.vb"
  local main_lines = {
    'Include "world.vb"',                                                       -- 1
    "Public Function TestNested(flag As Boolean, job As Task(Ship)) As Integer", -- 2
    "  Dim fleet(8) As Ship",                                                    -- 3
    "  Dim s = Ship With ( .tf = Transform With ( .pos = Vec3 With ( .x = 1.0 ) ) ) As Ship", -- 4
    "  Dim deep As Single = fleet(0).tf.pos.z",                                  -- 5
    "  With fleet(0)",                                                           -- 6
    "    .tf.pos.",                                                              -- 7
    "    With .tf",                                                              -- 8
    "      With .pos",                                                           -- 9
    "        .",                                                                 -- 10
    "      End With",                                                            -- 11
    "    End With",                                                              -- 12
    "  End With",                                                                -- 13
    "  Dim initShip As Ship = Ship With (",                                      -- 14
    "    .tf = Transform With (",                                                -- 15
    "      .",                                                                   -- 16
    "    ),",                                                                    -- 17
    "    .",                                                                     -- 18
    "  )",                                                                       -- 19
    "  If flag Then",                                                            -- 20
    "    Dim item As Vec3",                                                      -- 21
    "    item.",                                                                 -- 22
    "  Else",                                                                    -- 23
    "    Dim item As Ship",                                                      -- 24
    "    item.",                                                                 -- 25
    "  End If",                                                                  -- 26
    "  For idx = 0 To 7 Do",                                                     -- 27
    "    Dim z As Single = (Await job).tf.pos.",                                 -- 28
    "  End For",                                                                 -- 29
    "  Return 0",                                                                -- 30
    "End Function",                                                              -- 31
  }
  vim.fn.writefile(main_lines, main_path)

  local function has_label(items, label)
    for _, it in ipairs(items) do
      if it.label == label then return true end
    end
    return false
  end

  index.clear_cache()
  local uri = vim.uri_from_fname(main_path)
  local graph = index.collect_graph(main_path, main_lines)

  -- 1. Multi-line Structure Dim parsed all 3 fields (x, y, z)
  assert(graph.structs["Vec3"] and #graph.structs["Vec3"].fields == 3, "Expected 3 fields in multi-line Vec3")

  -- 2. `Dim s = Ship With (...) As Ship` preserved trailing `As Ship`
  local s_items = lsp.compute_completions(uri, 4, #"  Dim deep As Single = ")
  assert(has_label(s_items, "s"), "Expected local 's' in scope after line 4")
  local s_hov = lsp.compute_hover(uri, 3, 6) -- on `s`
  assert(s_hov and s_hov.contents.value:find("As Ship", 1, true), "Expected hover for 's' to show As Ship")

  -- 3. With-relative chain `.tf.pos.` inside `With fleet(0)` (line 7, 0-indexed 6)
  local wc_items = lsp.compute_completions(uri, 6, #"    .tf.pos.")
  assert(has_label(wc_items, "z"), "Expected Vec3 field 'z' on .tf.pos. inside With fleet(0)")

  -- 4. Nested `With fleet(0)` -> `With .tf` -> `With .pos` -> bare `.` (line 10, 0-indexed 9)
  local nw_items = lsp.compute_completions(uri, 9, #"        .")
  assert(has_label(nw_items, "y"), "Expected Vec3 field 'y' inside nested With .tf -> With .pos")

  -- 5. Nested multi-line inline `Ship With ( .tf = Transform With ( . ) , . )`
  local inner_init = lsp.compute_completions(uri, 15, #"      .")
  assert(has_label(inner_init, "pos") and has_label(inner_init, "vel"), "Expected Transform fields inside inner Transform With (")
  local outer_init = lsp.compute_completions(uri, 17, #"    .")
  assert(has_label(outer_init, "shield") and has_label(outer_init, "tf"), "Expected Ship fields inside outer Ship With (")

  -- 5b. Inline `Ship With (` field completion right after the opening paren
  local with_items = lsp.compute_completions(uri, 13, #"  Dim initShip As Ship = Ship With (")
  assert(has_label(with_items, "tf") and has_label(with_items, "shield"), "Expected Ship fields inside Ship With (")

  -- 5c. No struct fields inside a plain call's parens
  local call_items = lsp.compute_completions(uri, 4, #"  Dim deep As Single = fleet(")
  assert(not has_label(call_items, "tf"), "Expected no struct fields inside fleet(")

  -- 5d. Value position inside `Ship With (` (right after `=`) -> general completion,
  -- so types/locals are suggested but not the struct fields
  local val_items = lsp.compute_completions(uri, 14, #"    .tf = ")
  assert(has_label(val_items, "Transform"), "Expected type 'Transform' in value position completion")
  assert(not has_label(val_items, "tf"), "Expected no struct field 'tf' in value position completion")

  -- 6. Lexical block shadowing: `item` is Vec3 in If branch (line 22) and Ship in Else branch (line 25)
  local if_items = lsp.compute_completions(uri, 21, #"    item.")
  assert(has_label(if_items, "x") and not has_label(if_items, "shield"), "Expected item to be Vec3 in If branch")
  local else_items = lsp.compute_completions(uri, 24, #"    item.")
  assert(has_label(else_items, "shield") and not has_label(else_items, "x"), "Expected item to be Ship in Else branch")

  -- 7. For loop variable `idx` visible inside loop (line 28) and NOT outside (line 30)
  local in_for = lsp.compute_completions(uri, 27, #"    ")
  assert(has_label(in_for, "idx"), "Expected For loop var 'idx' inside For block")
  local out_for = lsp.compute_completions(uri, 29, #"  ")
  assert(not has_label(out_for, "idx"), "Did not expect For loop var 'idx' after End For")

  -- 8. `(Await job).tf.pos.` unwraps `Task(Ship)` -> `Ship` -> `Transform` -> `Vec3`
  local await_items = lsp.compute_completions(uri, 27, #"    Dim z As Single = (Await job).tf.pos.")
  assert(has_label(await_items, "z"), "Expected Vec3 field 'z' on (Await job).tf.pos.")

  -- 9. Nested field go-to-definition & hover on `fleet(0).tf.pos.z` (middle & leaf segments + local var + inline With)
  local z_col = #"  Dim deep As Single = fleet(0).tf.pos."
  local fdef = lsp.compute_definition(uri, 4, z_col)
  assert(fdef and fdef.uri:find("world.vb", 1, true) and fdef.range.start.line == 3, "Expected gd on .z to jump to world.vb:4")
  local fhov = lsp.compute_hover(uri, 4, z_col)
  assert(fhov and fhov.contents.value:find("Vec3.z As Single", 1, true), "Expected hover on .z to show Vec3.z As Single")

  local pos_col = #"  Dim deep As Single = fleet(0).tf."
  local pdef = lsp.compute_definition(uri, 4, pos_col)
  assert(pdef and pdef.uri:find("world.vb", 1, true) and pdef.range.start.line == 6, "Expected gd on .pos to jump to world.vb:7")

  local fleet_col = #"  Dim deep As Single = "
  local ldef = lsp.compute_definition(uri, 4, fleet_col)
  assert(ldef and ldef.uri:find("nested.vb", 1, true) and ldef.range.start.line == 2, "Expected gd on local 'fleet' to jump to Dim line 3")

  local inline_x_col = main_lines[4]:find(".x", 1, true) -- 0-based index of 'x'
  local xdef = lsp.compute_definition(uri, 3, inline_x_col)
  assert(xdef and xdef.uri:find("world.vb", 1, true) and xdef.range.start.line == 1, "Expected gd on inline With .x to jump to world.vb:2")

  vim.fn.delete(tmp, "rf")
end)

check("Signature help shows index parameter for array statics", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  vim.fn.writefile({
    "Public Static cg_bufs() As Integer",
    "Public Static cg_count = 0",
    "Public Function use() As Integer",
    "  Dim v As Integer = cg_bufs(",
    "  Dim w As Integer = cg_count(",
    "  Return v",
    "End Function",
  }, tmp .. "/main.vb")

  index.clear_cache()
  local uri = vim.uri_from_fname(tmp .. "/main.vb")

  -- Inside cg_bufs( -> array static, show index parameter
  local sig = lsp.compute_signature_help(uri, 3, #"  Dim v As Integer = cg_bufs(")
  assert(sig ~= nil, "Expected signature help for array static")
  assert(sig.signatures[1].parameters[1] and sig.signatures[1].parameters[1].label == "index As Integer",
    "Expected 'index As Integer' parameter")
  assert(sig.signatures[1].label:find("cg_bufs", 1, true), "Expected static name in signature label")
  assert(sig.signatures[1].label:find("As Integer", 1, true), "Expected element type in signature label")

  -- Scalar static -> no signature help
  local scalar_sig = lsp.compute_signature_help(uri, 4, #"  Dim w As Integer = cg_count(")
  assert(scalar_sig == nil, "Expected no signature help for scalar static")

  vim.fn.delete(tmp, "rf")
end)

check("Signature help shows fields for struct With constructor", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  vim.fn.writefile({
    "Public Structure Ship",
    "  Dim pos As Integer",
    "  Dim shield As Single",
    "End Structure",
    "Public Function use() As Integer",
    "  Dim s As Ship = Ship With (",
    "  Return 0",
    "End Function",
  }, tmp .. "/main.vb")

  index.clear_cache()
  local uri = vim.uri_from_fname(tmp .. "/main.vb")

  -- Inside Ship With ( -> show all fields as parameters
  local sig = lsp.compute_signature_help(uri, 5, #"  Dim s As Ship = Ship With (")
  assert(sig ~= nil, "Expected signature help for With constructor")
  assert(sig.signatures[1].parameters[1] and sig.signatures[1].parameters[1].label == "pos As Integer",
    "Expected 'pos As Integer' parameter")
  assert(sig.signatures[1].parameters[2] and sig.signatures[1].parameters[2].label == "shield As Single",
    "Expected 'shield As Single' parameter")
  assert(sig.signatures[1].label:find("Ship With", 1, true), "Expected struct name in signature label")

  -- With block form (no parens) -> no signature help
  vim.fn.writefile({
    "Public Structure Ship",
    "  Dim pos As Integer",
    "  Dim shield As Single",
    "End Structure",
    "Public Function use() As Integer",
    "  With s",
    "    .pos =",
    "  End With",
    "  Return 0",
    "End Function",
  }, tmp .. "/main.vb")
  index.clear_cache()
  local block_sig = lsp.compute_signature_help(uri, 5, #"  With s")
  assert(block_sig == nil, "Expected no signature help for With block")

  vim.fn.delete(tmp, "rf")
end)

check("New grammar features parse cleanly and produce expected nodes", function()
  vim.treesitter.language.add("verbose", { path = vim.fs.joinpath(vim.fn.getcwd(), "parser", "verbose.so") })
  local sample = [[
Public Structure Point(Of T)
  Dim x, y As T
End Structure

Public Structure Vec
  Dim x, y As Single
End Structure

Public Union Value
  Case IntVal(val As Integer)
  Case DblVal(d As Double)
  Case Empty
End Union

Public Operator +(a As Vec, b As Vec) As Vec
  Dim r As Vec
  r.x = a.x + b.x
  r.y = a.y + b.y
  Return r
End Operator

Public Operator -(a As Vec) As Vec
  Dim r As Vec
  r.x = -a.x
  r.y = -a.y
  Return r
End Operator

Public Function GenericIdentity(Of T)(ByRef v As T) As T
  Return v
End Function

Public Sub RunCallbacks(cb As FuncPtr(Integer) As Integer, done As SubPtr())
  Dim n As Integer = 0
  Defer
    Printf("cleanup %d\n", n)
  End Defer
  Defer Assert n >= 0
  While n < 10 Do
    n = n + 1
    If n = 3 Then
      Continue
    End If
    If n = 7 Then
      Break
    End If
  End While
  cb(1)
End Sub

Public Sub Data()
  Dim a(3) As Integer
  Dim b = 1,
      c = 2 As Integer
  Dim p As Vec(1.0, 2.0)
  Dim q As Point(Of Integer) = Point(Of Integer) With ( x = 1 )
  Dim big As Integer = 1e5
  Dim sci As Double = 2.5E+3
  Dim neg As Double = -3.5e-2
  Dim total As Integer = SizeOf(Integer) + SizeOf(Vec)
  Dim arr As Pointer = ArenaAlloc(a, Integer, 4)
  Dim fp As FuncPtr(Integer, Integer) As Integer
  AtomicStore(AddressOf(a(0)), Integer, 42)
  Dim ok As Boolean = AtomicCas(AddressOf(a(0)), Integer, 42, 7)
  AtomicFence()
  Dim s As String = $"sum={total}"
  Printf("%d %s %d %d\n", total, s, _
    b, c)
  Match total With
    Case 0 Then
      Printf("zero\n")
    Case Else
      Printf("other\n")
  End Match
End Sub
]]
  local parser = vim.treesitter.get_string_parser(sample, "verbose")
  local root = parser:parse()[1]:root()
  assert(not root:has_error(), "Tree-sitter reported syntax errors: " .. root:sexpr())
  local sexpr = root:sexpr()
  for _, t in ipairs({
    "union_declaration", "union_variant",
    "operator_declaration",
    "generic_params", "generic_type",
    "funcptr_type", "fp_param",
    "defer_statement",
    "break_statement", "continue_statement",
    "var_decl_list", "positional_struct_init",
  }) do
    assert(sexpr:find("(" .. t, 1, true), "Expected node '" .. t .. "' in parse tree")
  end
end)

check("tree-sitter augmentation indexes unions, operators, and generic signatures", function()
  vim.treesitter.language.add("verbose", { path = vim.fs.joinpath(vim.fn.getcwd(), "parser", "verbose.so") })
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  local path = tmp .. "/main.vb"
  -- 0-indexed lines:
  --  0 Description | 1 Union Msg | 2 Case Ping | 3 Case Pong | 4 End Union
  --  5 Structure Vec | 6 fields | 7 End Structure
  --  8 Operator + | 9 body | 10 End Operator
  -- 11 GenericIdentity(Of T) | 12 body | 13 End Function
  -- 14 UseIt | 15 Dim m As Msg | 16 Dim q = Msg. | 17 Return | 18 End Function
  vim.fn.writefile({
    'Description "A tagged message"',
    'Public Union Msg',
    '  Case Ping',
    '  Case Pong(n As Integer)',
    'End Union',
    'Public Structure Vec',
    '  Dim x, y As Single',
    'End Structure',
    'Public Operator +(a As Vec, b As Vec) As Vec',
    '  Return a',
    'End Operator',
    'Public Function GenericIdentity(Of T)(ByRef v As T) As T',
    '  Return v',
    'End Function',
    'Public Function UseIt() As Integer',
    '  Dim m As Msg',
    '  Dim q = Msg.',
    '  Return 0',
    'End Function',
  }, path)

  index.clear_cache()
  local uri = vim.uri_from_fname(path)
  local graph = index.collect_graph(path)

  -- 1. Union indexed with variants + Description doc
  local un = graph.unions["Msg"]
  assert(un ~= nil, "Union Msg not indexed")
  assert(#un.variants == 2, "Expected 2 variants, got " .. #un.variants)
  assert(un.variants[1].name == "Ping", "First variant should be Ping")
  assert(un.variants[2].name == "Pong" and un.variants[2].params == "n As Integer",
    "Pong variant should carry params 'n As Integer', got '" .. tostring(un.variants[2].params) .. "'")
  assert(un.doc == "A tagged message", "Union doc from Description, got " .. tostring(un.doc))

  -- 2. Union member completion: `Msg.` -> Ping, Pong
  local items = lsp.compute_completions(uri, 16, #"  Dim q = Msg.")
  local has_ping, has_pong = false, false
  for _, it in ipairs(items) do
    if it.label == "Ping" then has_ping = true end
    if it.label == "Pong" then has_pong = true end
  end
  assert(has_ping and has_pong, "Expected Msg. variants Ping/Pong in completion")

  -- 3. Union go-to-definition from a type reference (`Dim m As Msg`)
  local def = lsp.compute_definition(uri, 15, #"  Dim m As Msg")
  assert(def ~= nil and def.uri:find("main.vb", 1, true), "Expected gd to resolve union Msg")
  assert(def.range.start.line == 1, "Expected gd to land on the Union decl (line 1), got " .. tostring(def.range.start.line))

  -- 4. Union hover shows structure + doc
  local hov = lsp.compute_hover(uri, 1, #"Public Union Msg")
  assert(hov ~= nil and hov.contents.value:find("Union Msg", 1, true), "Expected union hover")
  assert(hov.contents.value:find("A tagged message", 1, true), "Expected Description doc in union hover")

  -- 5. Generic signature: regex would swallow "(Of T"; tree-sitter gives a clean param_list
  local gf = graph.functions["GenericIdentity"]
  assert(gf ~= nil, "GenericIdentity not indexed")
  assert(gf.param_list and #gf.param_list == 1, "Expected 1 clean param, got " .. tostring(gf.param_list and #gf.param_list))
  assert(gf.param_list[1].name == "v" and gf.param_list[1].type == "T", "Expected param 'v As T'")
  assert(gf.param_list[1].is_byref == true, "Expected ByRef param")
  assert(gf.generic_params and gf.generic_params[1] == "T", "Expected generic_params {T}")

  -- 6. Document symbols include the Union and the Operator overload
  local syms = lsp.compute_document_symbols(uri)
  local has_union, has_op = false, false
  for _, s in ipairs(syms) do
    if s.name == "Msg" and s.kind == 23 then has_union = true end
    if s.name == "Operator +" then has_op = true end
  end
  assert(has_union, "Expected Union 'Msg' in document symbols")
  assert(has_op, "Expected 'Operator +' in document symbols")

  vim.fn.delete(tmp, "rf")
end)

check("v0.18 grammar: Extern blocks, Alias, optional Do, unsigned/c_* types, escapes, declarator At", function()
  local parser_path = vim.fs.joinpath(vim.fn.getcwd(), "parser", "verbose.so")
  vim.treesitter.language.add("verbose", { path = parser_path })
  local parser = vim.treesitter.get_string_parser([[
Declare Extern
  Function vb_add Alias "vb_add_c"(a As c_int, b As c_int) As c_int
  Sub vb_touch Alias "vb_touch_c"()
End Declare

Declare Function plain Alias "plain_c"() As c_int

Public Static mmio As Integer At 0x4000 = 0

Public Function main() As Integer
  Dim s As String = "hi\u0041"
  Dim u As UByte = 5
  Dim ul As ULong = 9
  While u < 10
    u = u + 1
  End While
  For i = 0 To 7
    u = u + i
  End For
  Return 0
End Function
]], "verbose")
  local root = parser:parse()[1]:root()
  assert(not root:has_error(), "v0.18 sample reported syntax errors: " .. root:sexpr())
  local sexpr = root:sexpr()
  for _, needle in ipairs({ "extern_block", "extern_prototype", "alias" }) do
    assert(sexpr:find(needle, 1, true), "Expected '" .. needle .. "' node in parse tree")
  end
end)

check("index.lua indexes Declare Extern prototypes and aliased declares", function()
  local entry = index.parse_lines({
    "Declare Extern",
    "  Function vb_add Alias \"vb_add_c\"(a As c_int, b As c_int) As c_int",
    "  Sub vb_touch Alias \"vb_touch_c\"()",
    "End Declare",
    "",
    "Declare Function plain Alias \"plain_c\"() As c_int",
  }, "/tmp/vb_extern_test.vb")
  local add = entry.functions["vb_add"]
  assert(add ~= nil, "vb_add prototype not indexed")
  assert(add.kind == "Declare Function", "expected 'Declare Function', got " .. tostring(add.kind))
  assert(add.alias == "vb_add_c", "expected alias vb_add_c, got " .. tostring(add.alias))
  local touch = entry.functions["vb_touch"]
  assert(touch ~= nil, "vb_touch prototype not indexed")
  assert(touch.kind == "Declare Sub", "expected 'Declare Sub', got " .. tostring(touch.kind))
  local plain = entry.functions["plain"]
  assert(plain ~= nil, "aliased standalone declare not indexed")
  assert(plain.alias == "plain_c", "expected alias plain_c, got " .. tostring(plain.alias))
end)

check("autoend.classify maps block openers to End closers", function()
  local autoend = require("verbose.autoend")
  local cases = {
    { "  If x <> 0 Then", "End If" },
    { "Public If-less", nil },
    { "While i < 10 Do", "End While" },
    { "For i = 0 To 9", "End For" },
    { "Match v With", "End Match" },
    { "Select Case x", "End Select" },
    { "With obj", "End With" },
    { "Defer", "End Defer" },
    { "Test \"hello\"", "End Test" },
    { "Declare Extern", "End Declare" },
    { "Public Function main() As Integer", "End Function" },
    { "Private Sub helper()", "End Sub" },
    { "Public Async Function go() As Integer", "End Function" },
    { "Public Operator +(a As Vec, b As Vec) As Vec", "End Operator" },
    { "Public Structure Point", "End Structure" },
    { "Enum Color", "End Enum" },
  }
  for _, c in ipairs(cases) do
    assert(autoend.classify(c[1]) == c[2],
      string.format("classify(%q): expected %s, got %s", c[1], tostring(c[2]), tostring(autoend.classify(c[1]))))
  end
  -- Non-openers must stay nil (single-line forms, comments, declares)
  local non_openers = {
    "If x Then Return 1",
    "Defer IoPrintLn(\"x\")",
    "' If x Then",
    "Declare Function x() As Integer",
    "Dim y As Integer",
    "Public Static mmio As Integer At 0x4000 = 0",
    "End If",
    "",
  }
  for _, s in ipairs(non_openers) do
    assert(autoend.classify(s) == nil,
      string.format("classify(%q) should be nil, got %s", s, tostring(autoend.classify(s))))
  end
end)

check("autoend inserts the End closer when Enter is pressed at a block opener", function()
  local autoend = require("verbose.autoend")
  local real_mode = autoend._is_insert_mode
  autoend._is_insert_mode = function() return true end -- `nvim -l` cannot enter insert mode

  vim.cmd("enew")
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].expandtab = true
  vim.bo[buf].shiftwidth = 2
  -- Insert-mode cursors may rest one past EOL; normal-mode set_cursor clamps
  -- to the last character, so allow it while positioning in this test.
  vim.wo.virtualedit = "onemore"
  autoend.attach(buf)

  local cr = vim.api.nvim_replace_termcodes("<CR>", true, false, true)
  local fire_enter = function()
    vim.v.char = cr
    vim.api.nvim_exec_autocmds("InsertCharPre", { buffer = buf })
  end

  -- 1) Cursor at EOL of an opener line -> Enter indents + inserts the closer
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "If x <> 0 Then" })
  vim.api.nvim_win_set_cursor(0, { 1, 14 })
  vim.api.nvim_buf_set_lines(buf, 1, 1, false, { "" }) -- the line Enter creates
  fire_enter()
  vim.wait(300, function()
    local l = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1]
    return l ~= nil and l ~= ""
  end)
  local l2 = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1]
  assert(l2 == "  End If", "expected '  End If', got '" .. tostring(l2) .. "'")
  local cur = vim.api.nvim_win_get_cursor(0)
  assert(cur[1] == 2 and cur[2] == #l2, "cursor should rest at EOL of the closer, got " .. vim.inspect(cur))

  -- 2) Enter mid-line must NOT trigger (cursor not at EOL)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "If x <> 0 Then" })
  vim.api.nvim_win_set_cursor(0, { 1, 3 })
  vim.api.nvim_buf_set_lines(buf, 1, 1, false, { "" })
  fire_enter()
  vim.wait(200, function() return false end)
  local mid = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1]
  assert(mid ~= nil and not mid:match("End If"), "mid-line Enter must not insert a closer, got '" .. tostring(mid) .. "'")

  -- 3) A non-opener line must NOT trigger even with the cursor at EOL
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Dim y As Integer" })
  vim.api.nvim_win_set_cursor(0, { 1, 16 })
  vim.api.nvim_buf_set_lines(buf, 1, 1, false, { "" })
  fire_enter()
  vim.wait(200, function() return false end)
  local dim_next = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1]
  assert(dim_next == nil or dim_next == "", "non-opener must not insert a closer, got '" .. tostring(dim_next) .. "'")

  vim.cmd("bdelete!")
  vim.wo.virtualedit = ""
  autoend._is_insert_mode = real_mode
end)

print(string.format("\nSummary: %d/%d tests passed, %d failed.", passed, passed + failed, failed))
if failed > 0 then
  vim.cmd("cquit 1")
end
