import OSLog

/// OSLog + 파일 로거 (debug 는 CARELEVO_DEBUG_LOGS 빌드만)
class CareLevoLogger {
    private let logger: Logger
    private let fileManager = FileManager.default

    init(category: String) {
        logger = Logger(subsystem: "org.nightscout.CareLevoKit", category: category)
    }

    public func debug(_ msg: String, file: String = #file, _ function: String = #function, _ line: Int = #line) {
        #if CARELEVO_DEBUG_LOGS
            let message = "\(file.file) - \(function)#\(line): \(msg)"
            logger.debug("\(message, privacy: .public)")
            writeToFile(message, .debug)
        #endif
    }

    public func info(_ msg: String, file: String = #file, _ function: String = #function, _ line: Int = #line) {
        let message = "\(file.file) - \(function)#\(line): \(msg)"
        logger.info("\(message, privacy: .public)")
        writeToFile(message, .info)
    }

    public func warning(_ msg: String, file: String = #file, _ function: String = #function, _ line: Int = #line) {
        let message = "\(file.file) - \(function)#\(line): \(msg)"
        logger.warning("\(message, privacy: .public)")
        writeToFile(message, .notice)
    }

    public func error(_ msg: String, file: String = #file, _ function: String = #function, _ line: Int = #line) {
        let message = "\(file.file) - \(function)#\(line): \(msg)"
        logger.error("\(message, privacy: .public)")
        writeToFile(message, .error)
    }

    private func writeToFile(_ msg: String, _ type: OSLogEntryLog.Level) {
        if !fileManager.fileExists(atPath: logDir) {
            try? fileManager.createDirectory(atPath: logDir, withIntermediateDirectories: false, attributes: nil)
        }

        if !fileManager.fileExists(atPath: logFile) {
            createFile(at: startOfDay)
        } else if let attributes = try? fileManager.attributesOfItem(atPath: logFile),
                  let creationDate = attributes[.creationDate] as? Date, creationDate < startOfDay
        {
            // 날짜 바뀌면 기존 로그는 _prev 로 이동
            try? fileManager.removeItem(atPath: logFilePrev)
            try? fileManager.moveItem(atPath: logFile, toPath: logFilePrev)
            createFile(at: startOfDay)
        }

        let logEntry = "[\(dateFormatter.string(from: Date())) \(getLevel(type))] \(msg)\n"
        guard let data = logEntry.data(using: .utf8) else { return }
        try? data.append(fileURL: URL(fileURLWithPath: logFile))
    }

    private var startOfDay: Date {
        Calendar.current.startOfDay(for: Date())
    }

    private var logFile: String {
        getDocumentsDirectory().appendingPathComponent("carelevokit/carelevokit_log.txt").path
    }

    private var logDir: String {
        getDocumentsDirectory().appendingPathComponent("carelevokit").path
    }

    private var logFilePrev: String {
        getDocumentsDirectory().appendingPathComponent("carelevokit/carelevokit_log_prev.txt").path
    }

    private func getDocumentsDirectory() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var dateFormatter: DateFormatter {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return dateFormatter
    }

    private func createFile(at date: Date) {
        fileManager.createFile(atPath: logFile, contents: nil, attributes: [.creationDate: date])
    }

    /// 로그 공유용 파일 목록
    func getDebugLogs() -> [URL] {
        var items: [URL] = []
        if fileManager.fileExists(atPath: logFile) {
            items.append(URL(fileURLWithPath: logFile))
        }
        if fileManager.fileExists(atPath: logFilePrev) {
            items.append(URL(fileURLWithPath: logFilePrev))
        }
        return items
    }

    private func getLevel(_ type: OSLogEntryLog.Level) -> String {
        switch type {
        case .info: return "INFO"
        case .notice: return "WARNING"
        case .error: return "ERROR"
        case .fault: return "FAULT"
        case .debug: return "DEBUG"
        default: return "UNKNOWN"
        }
    }
}

private extension Data {
    func append(fileURL: URL) throws {
        if let fileHandle = FileHandle(forWritingAtPath: fileURL.path) {
            defer { fileHandle.closeFile() }
            fileHandle.seekToEndOfFile()
            fileHandle.write(self)
        } else {
            try write(to: fileURL, options: .atomic)
        }
    }
}

private extension String {
    var file: String { components(separatedBy: "/").last ?? "" }
}
