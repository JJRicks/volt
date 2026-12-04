// The Range estimate row's and the Range source sheet's words (MainActivity's range_algorithm row and RangeSourceSheet).

import VoltKit

extension L {
    static var rangeRow: String { TextCatalog.string("controls_feature_range_algorithm_short") }
    static var rangeRowScooter: String { TextCatalog.string("main_row_range_scooter") }
    static var rangeRowLearned: String { TextCatalog.string("main_row_range_learned") }
    static func rangeRowDescription(_ value: String) -> String { TextCatalog.string("main_row_range_description", value) }
    static var rangeTitle: String { TextCatalog.string("main_range_title") }
    static var rangeScooter: String { TextCatalog.string("main_range_scooter") }
    static var rangeVolt: String { TextCatalog.string("main_range_volt") }
    static var rangeExitSimulation: String { TextCatalog.string("main_range_exit_simulation") }
    static var rangeChecking: String { TextCatalog.string("main_range_checking") }
    static var rangeIntroTitle: String { TextCatalog.string("main_range_intro_title") }
    static var rangeIntroBody: String { TextCatalog.string("main_range_intro_body") }
    static var rangeMoreTitle: String { TextCatalog.string("main_range_more_title") }
    static var rangeMoreBody: String { TextCatalog.string("main_range_more_body") }
    static var rangeGotIt: String { TextCatalog.string("main_range_got_it") }
}
