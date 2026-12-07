// Check.java — the bridge to ANTLR for tests/antlr-test.rkt. It decides nothing: for each text of
// the file given (one text a line; `\n`, `\r` and `\\` written `\n`, `\r`, `\\`) it runs the lexer
// and the parser ANTLR generated from the specification's own grammar (parser/vcl.g4, copied as
// VCL.g4, the name its `grammar VCL;` line asks for) and prints one line of fields between tabs:
//
//   <n>
//   <the offset of the first text no lexer rule matches, or ->
//   <the number of syntax errors the parser reported>
//   <where its first one is: the offending token's offset, `end` at the end of the text, or ->
//   <the tree: the rules' names nested as the parse nests them, each token by its offset>
//   <the tokens, each TYPE:start:stop>
//   <the number of ambiguities ANTLR's prediction reported (asked for exact detection): places
//    where the grammar reads the text two ways and ANTLR takes the first>
//
// Offsets count characters from 0. The Racket test compares.
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.BitSet;
import org.antlr.v4.runtime.*;
import org.antlr.v4.runtime.atn.ATNConfigSet;
import org.antlr.v4.runtime.atn.PredictionMode;
import org.antlr.v4.runtime.dfa.DFA;
import org.antlr.v4.runtime.tree.*;

public class Check {
  static int firstLexError;
  static String firstSyntaxError;
  static int ambiguities;

  static void tree(ParseTree t, Parser p, StringBuilder out) {
    if (t instanceof ParserRuleContext) {
      out.append('(').append(p.getRuleNames()[((ParserRuleContext) t).getRuleIndex()]);
      for (int i = 0; i < t.getChildCount(); i++) { out.append(' '); tree(t.getChild(i), p, out); }
      out.append(')');
    } else if (t instanceof ErrorNode) {
      out.append('!');
    } else if (t instanceof TerminalNode) {
      Token k = ((TerminalNode) t).getSymbol();
      out.append(k.getType() == Token.EOF ? "$" : Integer.toString(k.getStartIndex()));
    }
  }

  static String unescape(String line) {
    StringBuilder s = new StringBuilder();
    for (int i = 0; i < line.length(); i++) {
      char c = line.charAt(i);
      if (c == '\\' && i + 1 < line.length()) {
        char d = line.charAt(++i);
        s.append(d == 'n' ? '\n' : d == 'r' ? '\r' : d);
      } else s.append(c);
    }
    return s.toString();
  }

  public static void main(String[] args) throws Exception {
    String[] lines = new String(Files.readAllBytes(Paths.get(args[0])), StandardCharsets.UTF_8).split("\n", -1);
    int count = Integer.parseInt(args[1]);
    StringBuilder out = new StringBuilder();
    java.io.PrintStream print = new java.io.PrintStream(new java.io.FileOutputStream(java.io.FileDescriptor.out), false, "UTF-8");
    for (int n = 0; n < count; n++) {
      String text = unescape(lines[n]);
      firstLexError = -1;
      VCLLexer lexer = new VCLLexer(CharStreams.fromString(text));
      lexer.removeErrorListeners();
      lexer.addErrorListener(new BaseErrorListener() {
        @Override public void syntaxError(Recognizer<?, ?> r, Object symbol, int line, int column, String message, RecognitionException e) {
          if (firstLexError < 0) firstLexError = ((Lexer) r)._tokenStartCharIndex;
        }
      });
      CommonTokenStream tokens = new CommonTokenStream(lexer);
      VCLParser parser = new VCLParser(tokens);
      parser.removeErrorListeners();
      parser.getInterpreter().setPredictionMode(PredictionMode.LL_EXACT_AMBIG_DETECTION);
      firstSyntaxError = "-";
      ambiguities = 0;
      parser.addErrorListener(new BaseErrorListener() {
        @Override public void reportAmbiguity(Parser r, DFA dfa, int start, int stop, boolean exact, BitSet alts, ATNConfigSet configs) {
          ambiguities++;
        }
        @Override public void syntaxError(Recognizer<?, ?> r, Object symbol, int line, int column, String message, RecognitionException e) {
          if (firstSyntaxError.equals("-")) {
            Token k = (Token) symbol;
            firstSyntaxError = k.getType() == Token.EOF ? "end" : Integer.toString(k.getStartIndex());
          }
        }
      });
      ParseTree t = parser.vcl();
      out.append(n).append('\t').append(firstLexError < 0 ? "-" : Integer.toString(firstLexError)).append('\t')
         .append(parser.getNumberOfSyntaxErrors()).append('\t').append(firstSyntaxError).append('\t');
      tree(t, parser, out);
      out.append('\t');
      Vocabulary names = lexer.getVocabulary();
      boolean first = true;
      for (Token k : tokens.getTokens()) {
        if (k.getType() == Token.EOF) continue;
        if (!first) out.append(' ');
        first = false;
        out.append(names.getSymbolicName(k.getType())).append(':').append(k.getStartIndex()).append(':').append(k.getStopIndex());
      }
      out.append('\t').append(ambiguities).append('\n');
      if (out.length() > 1 << 20) { print.print(out); out.setLength(0); }
    }
    print.print(out);
    print.flush();
  }
}
