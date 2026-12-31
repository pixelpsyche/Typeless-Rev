/// Which keys may act on next-word suggestions (the predictor's candidates after a commit).
///
/// Rime treats suggestions as an ordinary composition, so Space, Return or a punctuation key would
/// commit the highlighted one: "你好" then "," would type "你好吗,". Only these keys reach them:
/// a letter (starts the next pinyin and the suggestions go away), a number key that picks one, and
/// Escape (dismisses them). Every other key dismisses them first and then does its usual job.
public enum SuggestionKeys {
    private static let escape: Int32 = 0xff1b

    /// `count`: the suggestions on screen, numbered from 1.
    public static func reachSuggestions(_ key: RimeKeyEvent, count: Int) -> Bool {
        guard key.mask & ~RimeModifier.lock == 0 else { return false }
        switch key.keycode {
        case escape: return true
        case 0x61...0x7a: return true  // a-z
        case 0x31...0x39: return Int(key.keycode - 0x30) <= count  // 1-9
        default: return false
        }
    }
}
