import Foundation

/// Interface language. macOS picks it the same way as for any other app:
/// the first language in the Language & Region list that the app supports.
/// If Russian comes before English in that list the interface is in Russian,
/// otherwise it is in English.
enum L10n {
    static let isRussian: Bool =
        Bundle.preferredLocalizations(from: ["en", "ru"]).first == "ru"

    static func text(_ english: String, _ russian: String) -> String {
        isRussian ? russian : english
    }
}

/// Every interface string, in both languages, in one place.
enum Strings {
    // Window
    static let volume = L10n.text("Volume", "Громкость")
    static let evenOut = L10n.text("Even out loudness", "Выровнять громкость")
    static let evenOutHint = L10n.text("Quiet dialogue louder, explosions quieter",
                                       "Тихие диалоги громче, взрывы тише")
    static let noSound = L10n.text("No sound?", "Нет звука?")
    static let closeHint = L10n.text("Close the window to return to normal sound.",
                                     "Закройте окно — звук вернётся к обычному.")

    // “No sound?” popover
    static let helpTitle = L10n.text("If the sound is gone", "Если звук пропал")
    static let helpBody = L10n.text(
        "The app needs permission to record system audio. Open System Settings → Privacy & Security → Screen & System Audio Recording and turn on Volume Boost. Then quit and reopen the app.",
        "Приложению нужно разрешение на запись системного звука. Откройте Системные настройки → Конфиденциальность и безопасность → Запись экрана и системного звука и включите Volume Boost. Затем закройте и снова откройте приложение.")
    static let openSettings = L10n.text("Open Settings", "Открыть настройки")

    // Status line
    static let starting = L10n.text("Starting…", "Запуск…")
    static func running(_ device: String) -> String {
        L10n.text("Running · \(device)", "Работает · \(device)")
    }
    static let outputDeviceFallback = L10n.text("output device", "устройство вывода")

    // Errors
    static let errorCode = L10n.text("code", "код")
    static let errCapture = L10n.text("Couldn't capture system audio",
                                      "Не удалось перехватить системный звук")
    static let errCreateDevice = L10n.text("Couldn't create the audio device",
                                           "Не удалось создать аудиоустройство")
    static let errConnect = L10n.text("Couldn't connect audio processing",
                                      "Не удалось подключить обработку звука")
    static let errStart = L10n.text("Couldn't start audio", "Не удалось запустить звук")
    static let errReadSettings = L10n.text("Couldn't read audio settings",
                                           "Не удалось прочитать настройки звука")
    static let errDeviceName = L10n.text("Couldn't read the device name",
                                         "Не удалось прочитать имя устройства")
    static let errNoOutput = L10n.text("No audio output device", "Нет устройства вывода звука")
    static let errPrepareOutput = L10n.text("Couldn't prepare audio output",
                                            "Не удалось подготовить вывод звука")
    static let errOwnProcess = L10n.text("Couldn't identify the app's process",
                                         "Не удалось определить процесс приложения")
}
