// Checks the texts of a built Barik.app in both languages. Run by tests/language/run.sh, which
// compiles this together with AppLanguage.swift into the app, so Bundle.main is Barik's own.
import Foundation

func check(_ setting: String, _ text: String.LocalizationValue, _ expected: String, line: Int = #line) {
    AppLanguage.setting = setting
    guard L(text) == expected else {
        print("line \(line): \(setting): \"\(L(text))\", expected \"\(expected)\"")
        exit(1)
    }
}

let system = L("Quit Barik")
check("ja", "Quit Barik", "Barik を終了")
check("en", "Quit Barik", "Quit Barik")
check("ja-JP", "TODAY", "今日")
check("en", "TODAY", "Today")
check("JA", "Error: \("x")", "エラー: x")
check("ja", "in \(2)h \(5)m", "あと 2 時間 5 分")
check("en", "in \(2)h \(5)m", "in 2h 5m")
// The languages Barik already had stay available; a text they lack falls back to English.
check("fr", "TODAY", "Aujourd'hui")
check("fr", "Quit Barik", "Quit Barik")
// "auto" and a language Barik does not know leave it to macOS.
check("auto", "Quit Barik", system)
check("xx", "Quit Barik", system)

AppLanguage.setting = "ja"
guard AppLanguage.isJapanese, AppLanguage.locale.language.languageCode == .japanese else { exit(1) }
print("system: \(system)")
