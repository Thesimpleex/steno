import XCTest
@testable import Steno

final class GermanNumbersTests: XCTestCase {
    func testLongNumbersBecomeDigits() {
        for (words, digits) in [
            ("vor den Wahlen zwei tausend zehn befragt", "vor den Wahlen 2010 befragt"),
            ("seit zweitausendacht.", "seit 2008."),
            ("Von den tausendvierhundert Personen", "Von den 1400 Personen"),
            ("vierzehnhundert Leute", "1400 Leute"),
            ("viertausend achthundertzweiundneunzig Meter", "4892 Meter"),
            ("um siebzehn Uhr dreißig", "um 17 Uhr 30"),
            ("Zwanzig, vielleicht dreißig Leute", "20, vielleicht 30 Leute"),
            ("hundertfünfzigtausend Euro", "150.000 Euro"),
            ("sieben und sechzig Euro", "67 Euro"),
            ("neunzehn hundert neun und achtzig", "1989"),
            ("sechzehn und siebzehn", "16 und 17"),
            ("zwischen sechzehn und zwanzig Uhr", "zwischen 16 und 20 Uhr"),
        ] { XCTAssertEqual(GermanNumbers.digits(in: words), digits) }
    }

    func testEverythingElseStaysAsItIs() {
        for text in ["", "zwei oder drei Stück", "acht Prozent", "tausend Dank", "ein paar hundert Leute", "in den zwanziger Jahren", "der zwanzigste Mai",
                     "vier fünf sechs", "2008 und 1.250 Euro", "eine Million", "Ein Hund und eine Katze", "Achtung, Zehner!",
                     "hundert drei zwanzig", "fünf zehn Minuten", "Von tausend ein Kunde", "ein hundert Seiten langes Dokument",
                     "ein paar hunderttausend Euro", "zwanzig zwanzig", "(einundzwanzig)", "zwei und drei", "acht und", "und zwei",
                     "ein hundert drei und vierzig", "Platz eins hundert Punkte", "zwei und zwanzig und dreißig"] {
            XCTAssertEqual(GermanNumbers.digits(in: text), text)
        }
        XCTAssertEqual(GermanNumbers.digits(in: "zwischen sechs und zwanzig Leuten"), "zwischen sechs und 20 Leuten")
    }

    func testValues() {
        XCTAssertEqual(GermanNumbers.value("neunhundertneunundneunzigtausendneunhundertneunundneunzig"), 999_999)
        XCTAssertEqual(GermanNumbers.value("hundertundeins"), 101)
        for word in ["", "und", "tausendundund", "zehnhundertzehnzehn", "zwanzigeins", "hunde"] { XCTAssertNil(GermanNumbers.value(word), word) }
    }
}
