package enum JavaChunkStatus {
    package static func isComplete(_ status: String?, dataVersion: Int) -> Bool {
        guard let status else { return true }
        let value = name(status)
        return value == "full" || dataVersion < 1911 && ["postprocessed", "fullchunk"].contains(value)
    }

    package static func canRead(_ status: String, dataVersion: Int) -> Bool {
        isComplete(status, dataVersion: dataVersion) || ["initialize_light", "light", "spawn"].contains(name(status))
    }

    private static func name(_ status: String) -> String {
        status.hasPrefix("minecraft:") ? String(status.dropFirst(10)) : status
    }
}
