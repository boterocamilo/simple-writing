import SimpleTranslate

extension SimpleTranslator {
    /// The Mac app's translator: models in `Application Support/Simple/BergamotModels`, the engine
    /// detached with the 20 s idle teardown, the target language in the standard defaults.
    @MainActor static let shared = SimpleTranslator()
}
