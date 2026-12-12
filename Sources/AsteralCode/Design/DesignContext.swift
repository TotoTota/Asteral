import Foundation

/// What a design session needs beyond a code session: the design, its system, a renderer, and whether the model can see.
@MainActor
final class DesignContext {
    var design: DesignProject
    var system: DesignSystem?
    let renderer = DesignRenderer()
    var canSee: () -> Bool

    init(design: DesignProject, system: DesignSystem?, canSee: @escaping () -> Bool) {
        self.design = design
        self.system = system
        self.canSee = canSee
    }
}
