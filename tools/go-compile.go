// Compile the supported single-file Go subset into typed Lispect.
// Only this driver runs under Go. The input is parsed and type-checked as data.
package main

import (
	"fmt"
	"go/ast"
	"go/constant"
	"go/importer"
	"go/parser"
	"go/token"
	"go/types"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"unicode/utf8"
)

var files = token.NewFileSet()
var info = types.Info{
	Types: make(map[ast.Expr]types.TypeAndValue),
	Defs:  make(map[*ast.Ident]types.Object),
	Uses:  make(map[*ast.Ident]types.Object),
}

func fail(format string, args ...any) {
	fmt.Fprintf(os.Stderr, "lispect: "+format+"\n", args...)
	os.Exit(1)
}

func reject(n ast.Node, reason string) {
	fail("%s: unsupported Go %s", files.Position(n.Pos()), reason)
}

// Lispect folds case. Bind references by Go declaration position instead.
func name(id *ast.Ident) string {
	return fmt.Sprintf("go%d", info.ObjectOf(id).Pos())
}

func scalar(e ast.Expr) string {
	switch info.TypeOf(e) {
	case types.Typ[types.String], types.Typ[types.UntypedString]:
		return "str"
	case types.Typ[types.Int], types.Typ[types.Int64], types.Typ[types.UntypedInt]:
		return "i64"
	case types.Typ[types.Bool], types.Typ[types.UntypedBool]:
		return "bool"
	}
	reject(e, fmt.Sprintf("type %v", info.TypeOf(e)))
	return ""
}

func quote(s string) string {
	return `"` + strings.NewReplacer("\\", `\\`, "\"", `\"`, "\n", `\n`, "\r", `\r`, "\t", `\t`).Replace(s) + `"`
}

func symbol(e ast.Expr) string {
	s, ok := e.(*ast.SelectorExpr)
	if !ok {
		return ""
	}
	if p, ok := s.X.(*ast.Ident); ok {
		if pkg, ok := info.Uses[p].(*types.PkgName); ok {
			return pkg.Imported().Path() + "." + s.Sel.Name
		}
	}
	return ""
}

func localCall(id *ast.Ident, args []ast.Expr) string {
	parts := []string{name(id)}
	for _, a := range args {
		parts = append(parts, expr(a))
	}
	return "(" + strings.Join(parts, " ") + ")"
}

func expr(e ast.Expr) string {
	kind := scalar(e)
	if v := info.Types[e].Value; v != nil {
		switch kind {
		case "str":
			s := constant.StringVal(v)
			if !utf8.ValidString(s) || strings.ContainsRune(s, 0) {
				reject(e, "string containing NUL or invalid UTF-8")
			}
			return quote(s)
		case "bool":
			return strconv.FormatBool(constant.BoolVal(v))
		case "i64":
			n, ok := constant.Int64Val(v)
			if !ok {
				reject(e, "integer outside int64")
			}
			return strconv.FormatInt(n, 10)
		}
	}
	switch x := e.(type) {
	case *ast.ParenExpr:
		return expr(x.X)
	case *ast.Ident:
		return name(x)
	case *ast.BinaryExpr:
		op := map[string]string{"+": "+", "-": "-", "*": "*", "==": "=", "!=": "/=", "<": "<", ">": ">", "<=": "<=", ">=": ">=", "&&": "and", "||": "or"}[x.Op.String()]
		if op == "" {
			reject(x, "operator "+x.Op.String())
		}
		if kind == "str" {
			op = "cat"
		} else if scalar(x.X) == "str" && op != "=" && op != "/=" {
			reject(x, "ordered string comparison")
		}
		return fmt.Sprintf("(%s %s %s)", op, expr(x.X), expr(x.Y))
	case *ast.UnaryExpr:
		if x.Op == token.NOT {
			return "(not " + expr(x.X) + ")"
		}
		if x.Op == token.SUB {
			return "(- " + expr(x.X) + ")"
		}
	case *ast.IndexExpr:
		if symbol(x.X) == "os.Args" {
			if n := info.Types[x.Index].Value; n == nil || constant.Sign(n) <= 0 {
				reject(x, "argument index (use a positive constant)")
			}
			return "(arg (- " + expr(x.Index) + " 1))"
		}
	case *ast.CallExpr:
		if id, ok := x.Fun.(*ast.Ident); ok {
			if b, ok := info.Uses[id].(*types.Builtin); ok && b.Name() == "len" {
				if symbol(x.Args[0]) == "os.Args" {
					return "(+ (argc) 1)"
				}
				if scalar(x.Args[0]) == "str" {
					return "(bytes " + expr(x.Args[0]) + ")"
				}
			}
			if _, ok := info.Uses[id].(*types.Func); ok {
				return localCall(id, x.Args)
			}
		}
	}
	reject(e, "expression")
	return ""
}

func display(a ast.Expr) string {
	s := expr(a)
	switch scalar(a) {
	case "i64":
		return "(decimal " + s + ")"
	case "bool":
		return "(if " + s + ` "true" "false")`
	}
	return s
}

// Keep format scanning explicit so unsupported verbs cannot change the output.
func formatted(c *ast.CallExpr) []string {
	v := info.Types[c.Args[0]].Value
	if v == nil {
		reject(c, "nonconstant format")
	}
	format := constant.StringVal(v)
	if !utf8.ValidString(format) || strings.ContainsRune(format, 0) {
		reject(c, "format string")
	}
	var parts []string
	arg := 1
	for {
		before, after, found := strings.Cut(format, "%")
		if before != "" {
			parts = append(parts, quote(before))
		}
		if !found {
			break
		}
		if after == "" {
			reject(c, "incomplete format")
		}
		verb := after[0]
		format = after[1:]
		if verb == '%' {
			parts = append(parts, `"%"`)
			continue
		}
		if arg >= len(c.Args) {
			reject(c, "missing format argument")
		}
		a := c.Args[arg]
		if verb != 'v' && map[byte]string{'d': "i64", 's': "str", 't': "bool"}[verb] != scalar(a) {
			reject(c, "format verb or argument type")
		}
		parts = append(parts, display(a))
		arg++
	}
	if arg != len(c.Args) {
		reject(c, "extra format argument")
	}
	return parts
}

func callStatement(c *ast.CallExpr) string {
	fn := symbol(c.Fun)
	if id, ok := c.Fun.(*ast.Ident); ok {
		if _, ok := info.Uses[id].(*types.Func); ok {
			return localCall(id, c.Args)
		}
		if b, ok := info.Uses[id].(*types.Builtin); ok {
			fn = b.Name()
		}
	}
	if c.Ellipsis.IsValid() {
		reject(c, "variadic expansion")
	}
	var pieces []string
	switch fn {
	case "fmt.Printf":
		pieces = formatted(c)
	case "fmt.Print", "fmt.Println", "print", "println":
		line := strings.HasSuffix(fn, "ln")
		prev := ""
		for _, a := range c.Args {
			k := scalar(a)
			if prev != "" && (line || (fn == "fmt.Print" && prev != "str" && k != "str")) {
				pieces = append(pieces, `" "`)
			}
			pieces = append(pieces, display(a))
			prev = k
		}
		if line {
			pieces = append(pieces, `"\n"`)
		}
	default:
		reject(c, "output call")
	}
	var joined strings.Builder
	for _, s := range pieces {
		fmt.Fprintf(&joined, "(cat %s ", s)
	}
	joined.WriteString(`""`)
	joined.WriteString(strings.Repeat(")", len(pieces)))
	text := joined.String()
	if strings.HasPrefix(fn, "fmt.") {
		return "(write " + text + ")"
	}
	return `(console "stderr" ` + text + ")"
}

func function(f *ast.FuncDecl) string {
	if f.Recv != nil || f.Type.TypeParams != nil || f.Body == nil || f.Name.Name == "init" || f.Name.Name == "_" {
		reject(f, "function declaration")
	}
	var params []string
	for _, field := range f.Type.Params.List {
		if len(field.Names) == 0 {
			reject(field, "unnamed parameter")
		}
		for _, id := range field.Names {
			params = append(params, "("+name(id)+" "+scalar(field.Type)+")")
		}
	}
	result := "unit"
	if r := f.Type.Results; r != nil {
		if len(r.List) != 1 || len(r.List[0].Names) > 0 {
			reject(r, "function results")
		}
		result = scalar(r.List[0].Type)
	}
	var body strings.Builder
	fmt.Fprintf(&body, "(defun %s (%s) %s\n", name(f.Name), strings.Join(params, " "), result)
	depth := 0
	for i, stmt := range f.Body.List {
		switch s := stmt.(type) {
		case *ast.DeclStmt:
			d := s.Decl.(*ast.GenDecl)
			if d.Tok == token.CONST {
				continue
			}
			if d.Tok != token.VAR {
				reject(s, "local declaration")
			}
			for _, spec := range d.Specs {
				v := spec.(*ast.ValueSpec)
				if len(v.Names) != 1 || len(v.Values) != 1 || v.Names[0].Name == "_" {
					reject(v, "variable declaration")
				}
				fmt.Fprintf(&body, "(let ((%s %s))\n", name(v.Names[0]), expr(v.Values[0]))
				depth++
			}
		case *ast.AssignStmt:
			if s.Tok != token.DEFINE || len(s.Lhs) != 1 {
				reject(s, "assignment")
			}
			id := s.Lhs[0].(*ast.Ident)
			if id.Name == "_" {
				reject(s, "blank binding")
			}
			fmt.Fprintf(&body, "(let ((%s %s))\n", name(id), expr(s.Rhs[0]))
			depth++
		case *ast.ExprStmt:
			call, ok := s.X.(*ast.CallExpr)
			if !ok {
				reject(s, "statement")
			}
			fmt.Fprintln(&body, callStatement(call))
		case *ast.ReturnStmt:
			if i != len(f.Body.List)-1 || len(s.Results) != 1 {
				reject(s, "return")
			}
			fmt.Fprintln(&body, expr(s.Results[0]))
		default:
			reject(s, "statement")
		}
	}
	if result == "unit" {
		body.WriteString("(progn)")
	}
	return body.String() + strings.Repeat(")", depth+1)
}

func translate(path string) string {
	file, err := parser.ParseFile(files, path, nil, 0)
	if err != nil {
		fail("%v", err)
	}
	if file.Name.Name != "main" {
		fail("%s: expected package main", path)
	}
	for _, spec := range file.Imports {
		pkg, _ := strconv.Unquote(spec.Path.Value)
		if (pkg != "fmt" && pkg != "os") || (spec.Name != nil && (spec.Name.Name == "." || spec.Name.Name == "_")) {
			reject(spec, "import "+pkg)
		}
	}
	cfg := types.Config{Importer: importer.ForCompiler(files, "source", nil)}
	pkg, err := cfg.Check("main", files, []*ast.File{file}, &info)
	if err != nil {
		fail("%v", err)
	}
	entry, ok := pkg.Scope().Lookup("main").(*types.Func)
	if !ok {
		fail("%s: expected func main()", path)
	}
	var out strings.Builder
	for _, decl := range file.Decls {
		switch d := decl.(type) {
		case *ast.GenDecl:
			if d.Tok != token.IMPORT && d.Tok != token.CONST {
				reject(d, "package declaration")
			}
		case *ast.FuncDecl:
			fmt.Fprintln(&out, function(d))
		}
	}
	fmt.Fprintf(&out, "(go%d)\n", entry.Pos())
	return out.String()
}

func build(host, source, dest string) error {
	src, err := os.Stat(source)
	if err != nil {
		return err
	}
	if dst, err := os.Lstat(dest); err == nil && (!dst.Mode().IsRegular() || os.SameFile(src, dst)) {
		return fmt.Errorf("invalid executable output: %s", dest)
	}
	program := translate(source)
	tmp, err := os.MkdirTemp(filepath.Dir(dest), ".lispect-go-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	exe := filepath.Join(tmp, "program")
	cmd := exec.Command(host, "build", "--arm64", "-", "-o", exe)
	cmd.Stdin = strings.NewReader(program)
	cmd.Stderr = os.Stderr
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("building translated Lispect: %w", err)
	}
	return os.Rename(exe, dest)
}

func main() {
	if len(os.Args) == 5 && os.Args[4] == "--help" {
		fmt.Println("lispect compile FILE.go -o EXE  |  experimental single-file Go subset for Apple silicon")
		return
	}
	if len(os.Args) != 6 || os.Args[4] != "-o" {
		fail("usage: lispect compile FILE.go -o EXE")
	}
	if runtime.GOOS != "darwin" || runtime.GOARCH != "arm64" {
		fail("Go compilation requires Apple silicon macOS")
	}
	if err := build(os.Args[2], os.Args[3], os.Args[5]); err != nil {
		fail("%v", err)
	}
}
