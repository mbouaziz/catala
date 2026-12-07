Verify that prose-only edits in a module or included file do not trigger
downstream rebuilds or test re-execution, while code, heading, and directive
edits still trigger the expected rebuilds.

  $ cat > clerk.toml <<'EOF'
  > [project]
  > include_dirs = ["."]
  > EOF

  $ cat > base.catala_en <<'EOF'
  > > Module Base
  > 
  > # Article 1
  > 
  > This is the original statutory prose for Article 1.
  > 
  > ```catala-metadata
  > declaration scope Base_calc:
  >   output amount content money
  > ```
  > 
  > ```catala
  > scope Base_calc:
  >   definition amount equals $100
  > ```
  > 
  > Original trailing prose.
  > EOF

  $ cat > inc.catala_en <<'EOF'
  > Included prose paragraph.
  > 
  > ```catala
  > declaration scope Helper:
  >   output bonus content money
  > 
  > scope Helper:
  >   definition bonus equals $25
  > ```
  > EOF

  $ cat > app.catala_en <<'EOF'
  > > Using Base
  > > Include: inc.catala_en
  > 
  > ```catala
  > #[test]
  > declaration scope App_test:
  >   b scope Base.Base_calc
  >   h scope Helper
  >   output total content money
  > 
  > scope App_test:
  >   definition total equals b.amount + h.bonus
  >   assertion total = $125
  > ```
  > EOF

Cold test build succeeds and populates _build/.ninja_log:
  $ clerk test app.catala_en > /dev/null 2>&1
  $ BEFORE=$(wc -l < _build/.ninja_log)

1. Prose-only edit (same line count + trailing prose) in Base should NOT
trigger catala codegen, ocaml compilation, or test re-runs:
  $ sleep 1
  $ cat > base.catala_en <<'EOF'
  > > Module Base
  > 
  > # Article 1
  > 
  > Updated statutory commentary for Article 1 (prose only).
  > 
  > ```catala-metadata
  > declaration scope Base_calc:
  >   output amount content money
  > ```
  > 
  > ```catala
  > scope Base_calc:
  >   definition amount equals $100
  > ```
  > 
  > Updated trailing prose.
  > Extra trailing prose line.
  > EOF
  $ clerk test app.catala_en > /dev/null 2>&1
  $ tail -n +$((BEFORE + 1)) _build/.ninja_log | awk '{print $4}' | grep -E '(\.ml|\.cmxs|@test)$' || echo "no downstream rebuilds"
  no downstream rebuilds

2. Prose-only edit in an included file (inc.catala_en) should NOT trigger
downstream rebuilds or test re-runs either:
  $ BEFORE=$(wc -l < _build/.ninja_log)
  $ sleep 1
  $ cat > inc.catala_en <<'EOF'
  > Edited included prose paragraph.
  > 
  > ```catala
  > declaration scope Helper:
  >   output bonus content money
  > 
  > scope Helper:
  >   definition bonus equals $25
  > ```
  > EOF
  $ clerk test app.catala_en > /dev/null 2>&1
  $ tail -n +$((BEFORE + 1)) _build/.ninja_log | awk '{print $4}' | grep -E '(\.ml|\.cmxs|@test)$' || echo "no downstream rebuilds"
  no downstream rebuilds

3. Code edit in included file (inc.catala_en) MUST trigger test re-run (and fail assertion):
  $ sleep 1
  $ cat > inc.catala_en <<'EOF'
  > Edited included prose paragraph.
  > 
  > ```catala
  > declaration scope Helper:
  >   output bonus content money
  > 
  > scope Helper:
  >   definition bonus equals $30
  > ```
  > EOF
  $ clerk test app.catala_en > /dev/null 2>&1
  [1]

4. Restore inc.catala_en, then edit a heading in base.catala_en (which affects
Pos.law_headings) — MUST trigger rebuild of Base:
  $ sleep 1
  $ cat > inc.catala_en <<'EOF'
  > Edited included prose paragraph.
  > 
  > ```catala
  > declaration scope Helper:
  >   output bonus content money
  > 
  > scope Helper:
  >   definition bonus equals $25
  > ```
  > EOF
  $ clerk test app.catala_en > /dev/null 2>&1
  $ BEFORE=$(wc -l < _build/.ninja_log)
  $ sleep 1
  $ cat > base.catala_en <<'EOF'
  > > Module Base
  > 
  > # Article 1 bis
  > 
  > Updated statutory commentary for Article 1 (prose only).
  > 
  > ```catala-metadata
  > declaration scope Base_calc:
  >   output amount content money
  > ```
  > 
  > ```catala
  > scope Base_calc:
  >   definition amount equals $100
  > ```
  > EOF
  $ clerk test app.catala_en > /dev/null 2>&1
  $ tail -n +$((BEFORE + 1)) _build/.ninja_log | awk '{print $4}' | grep -q 'Base\.ml$' && echo "heading edit rebuilt Base.ml"
  heading edit rebuilt Base.ml
