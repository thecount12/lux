import Testing
@testable import LuxCore

@Suite("Scanner")
struct ScannerTests {
    @Test("tokenizes a simple print statement")
    func simplePrint() {
        let tokens = Scanner.tokenize("print 42;")
        #expect(tokens.map(\.type) == [.print, .number, .semicolon, .eof])
        #expect(tokens[1].lexeme == "42")
    }

    @Test("recognizes keywords and identifiers")
    func keywordsAndIds() {
        let tokens = Scanner.tokenize("fun foo() { var x = true; }")
        #expect(tokens.map(\.type) == [
            .fun, .identifier, .leftParen, .rightParen,
            .leftBrace, .var, .identifier, .equal, .true, .semicolon,
            .rightBrace, .eof,
        ])
        #expect(tokens[1].lexeme == "foo")
        #expect(tokens[6].lexeme == "x")
    }

    @Test("handles strings with escapes")
    func strings() {
        let tokens = Scanner.tokenize(#""hello \"world\"""#)
        #expect(tokens.map(\.type) == [.string, .eof])
        #expect(tokens[0].lexeme == #""hello \"world\"""#)
    }

    @Test("skips line and block comments")
    func comments() {
        let source = """
        // line comment
        print 1; /* block
        comment */ print 2;
        """
        let tokens = Scanner.tokenize(source)
        #expect(tokens.map(\.type) == [.print, .number, .semicolon, .print, .number, .semicolon, .eof])
        #expect(tokens[0].line == 2)
        #expect(tokens[3].line == 3)
    }

    @Test("two-character operators")
    func twoCharOps() {
        let tokens = Scanner.tokenize("!= == <= >=")
        #expect(tokens.map(\.type) == [.bangEqual, .equalEqual, .lessEqual, .greaterEqual, .eof])
    }

    @Test("unterminated string yields error")
    func unterminatedString() {
        let tokens = Scanner.tokenize("\"oops")
        #expect(tokens.count == 1)
        #expect(tokens[0].type == .error)
        #expect(tokens[0].lexeme == "Unterminated string.")
    }
}
