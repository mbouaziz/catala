Verify that body-only edits in a Catala module do not recompile downstream
modules (neither Catala codegen nor OCaml compilation), while tests still
re-run and observe the updated value, and signature edits still rebuild
downstream modules.

  $ cat > clerk.toml <<'EOF'
  > [project]
  > include_dirs = ["."]
  > EOF

  $ cat > base.catala_en <<'EOF'
  > > Module Base
  > 
  > ```catala-metadata
  > declaration structure Params:
  >   data rate content money
  > 
  > declaration scope Base_calc:
  >   output amount content money
  > ```
  > 
  > ```catala
  > scope Base_calc:
  >   definition amount equals $100
  > ```
  > EOF

  $ cat > mid.catala_en <<'EOF'
  > > Module Mid
  > > Using Base
  > 
  > ```catala-metadata
  > declaration scope Mid_calc:
  >   b scope Base.Base_calc
  >   output doubled content money
  > ```
  > 
  > ```catala
  > scope Mid_calc:
  >   definition doubled equals b.amount * 2
  > ```
  > EOF

  $ cat > test_app.catala_en <<'EOF'
  > > Using Mid
  > 
  > ```catala
  > #[test]
  > declaration scope App_test:
  >   m scope Mid.Mid_calc
  >   output res content money
  > 
  > scope App_test:
  >   definition res equals m.doubled
  >   assertion res = $200
  > ```
  > EOF

Cold build and test (OCaml backend + interpreted) succeed:
  $ clerk test -b ocaml test_app.catala_en > /dev/null 2>&1
  $ clerk test test_app.catala_en > /dev/null 2>&1
  $ BEFORE=$(wc -l < _build/.ninja_log)

1. Body-only edit in Base ($100 -> $100 + $0, same value, changed body) MUST
rebuild Base.ml/Base.cmx/Base.cmxs, MUST NOT rebuild Mid.ml/Mid.cmi/Mid.cmx/Mid.cmxs,
and tests must still pass:
  $ sleep 1
  $ cat > base.catala_en <<'EOF'
  > > Module Base
  > 
  > ```catala-metadata
  > declaration structure Params:
  >   data rate content money
  > 
  > declaration scope Base_calc:
  >   output amount content money
  > ```
  > 
  > ```catala
  > scope Base_calc:
  >   definition amount equals $50 + $50
  > ```
  > EOF
  $ clerk test test_app.catala_en > /dev/null 2>&1
  $ tail -n +$((BEFORE + 1)) _build/.ninja_log | awk '{print $4}' | grep -E '/Base\.(ml|cmx|cmxs)$' | sort -u
  _build/ocaml/Base.cmx
  _build/ocaml/Base.cmxs
  _build/ocaml/Base.ml
  $ tail -n +$((BEFORE + 1)) _build/.ninja_log | awk '{print $4}' | grep -E '/Mid\.(ml|cmi|cmx|cmxs)$' || echo "Mid untouched"
  Mid untouched

2. Body-only edit in Base that changes the computed value ($100 -> $150) MUST
NOT rebuild Mid, MUST cause interpreted AND compiled OCaml tests to observe the
new value ($300 != $200) and fail the assertion cleanly without OCaml link/dynlink
errors:
  $ BEFORE=$(wc -l < _build/.ninja_log)
  $ sleep 1
  $ cat > base.catala_en <<'EOF'
  > > Module Base
  > 
  > ```catala-metadata
  > declaration structure Params:
  >   data rate content money
  > 
  > declaration scope Base_calc:
  >   output amount content money
  > ```
  > 
  > ```catala
  > scope Base_calc:
  >   definition amount equals $150
  > ```
  > EOF
  $ clerk test test_app.catala_en > /dev/null 2>&1
  [1]
  $ tail -n +$((BEFORE + 1)) _build/.ninja_log | awk '{print $4}' | grep -E '/Mid\.(ml|cmi|cmx|cmxs)$' || echo "Mid untouched"
  Mid untouched
  $ clerk test -b ocaml test_app.catala_en > /dev/null 2>&1
  [1]

3. Update assertion in test_app.catala_en to $300 -> both interpreted and OCaml
backend tests pass cleanly with untouched Mid.cmx/Mid.cmxs:
  $ sleep 1
  $ cat > test_app.catala_en <<'EOF'
  > > Using Mid
  > 
  > ```catala
  > #[test]
  > declaration scope App_test:
  >   m scope Mid.Mid_calc
  >   output res content money
  > 
  > scope App_test:
  >   definition res equals m.doubled
  >   assertion res = $300
  > ```
  > EOF
  $ clerk test test_app.catala_en > /dev/null 2>&1
  $ clerk test -b ocaml test_app.catala_en > /dev/null 2>&1

4. Interface edit in Base (adding an exported field to Params) MUST rebuild Mid:
  $ BEFORE=$(wc -l < _build/.ninja_log)
  $ sleep 1
  $ cat > base.catala_en <<'EOF'
  > > Module Base
  > 
  > ```catala-metadata
  > declaration structure Params:
  >   data rate content money
  >   data cap content money
  > 
  > declaration scope Base_calc:
  >   output amount content money
  > ```
  > 
  > ```catala
  > scope Base_calc:
  >   definition amount equals $150
  > ```
  > EOF
  $ clerk test test_app.catala_en > /dev/null 2>&1
  $ tail -n +$((BEFORE + 1)) _build/.ninja_log | awk '{print $4}' | grep -E '/Mid\.ml$'
  _build/ocaml/Mid.ml
