import Testing
import Starling

@Suite struct WrappingTests {
    @Test func breaksAtTheSpacesBeforeTheWordThatCrossesTheWidth() {
        #expect("the quick brown fox".wrapped(toWidth: 10) == ["the quick", "brown fox"])
        #expect("the quick   brown fox".wrapped(toWidth: 9) == ["the quick", "brown fox"])
    }

    @Test func breaksWithinAWordOnlyWhenItIsWiderThanALine() {
        #expect("abcdefghij kl".wrapped(toWidth: 4) == ["abcd", "efgh", "ij", "kl"])
        #expect("  indented".wrapped(toWidth: 5) == ["  ind", "ented"])
    }

    @Test func newlinesAlwaysEndALine() {
        #expect("one\ntwo three".wrapped(toWidth: 20) == ["one", "two three"])
        #expect("one  \n\ntwo".wrapped(toWidth: 20) == ["one", "", "two"])
    }

    @Test func wideCharactersCountTwoColumns() {
        #expect("日本語のテキスト".wrapped(toWidth: 6) == ["日本語", "のテキ", "スト"])
        #expect("hi 😀😀 there".wrapped(toWidth: 7) == ["hi 😀😀", "there"])
        // A character wider than a line still takes a line of its own.
        #expect("中".wrapped(toWidth: 1) == ["中"])
        // An accent that follows its letter joins it, so it takes no column of its own.
        #expect("cafe\u{301} cre\u{300}me bru\u{302}le\u{301}e".wrapped(toWidth: 10)
            == ["cafe\u{301} cre\u{300}me", "bru\u{302}le\u{301}e"])
    }

    @Test func textThatFitsIsOneLine() {
        #expect("fits".wrapped(toWidth: 4) == ["fits"])
        #expect("".wrapped(toWidth: 4) == [""])
    }
}
