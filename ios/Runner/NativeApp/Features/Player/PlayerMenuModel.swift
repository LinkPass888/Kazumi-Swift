import Foundation

@Observable
final class PlayerMenuModel {
    var menuOpen = false
    var menuOpenedAt = Date()
    var probeSawMenu = false
    var probeLastSeen = Date()
    var hideGeneration = 0
    var activeSheet: PlayerSheet?
    var mediaURLCopied = false
    var mediaURLCopiedSerial = 0
    var sleepTimerEnd: Date?
    var sleepTimerChosenMinutes: Int?
    var sleepTimerTask: Task<Void, Never>?
    var sleepTimerGeneration = 0
    var isPlayerScreenOnScreen = false
    var playerSourceController: InfoController?
    var openRuleShopAfterSourceSheet = false
}
