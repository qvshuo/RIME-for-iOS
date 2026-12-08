import Foundation
import RimeEngineC

public enum RimeDictionaryDeployment {
    private static let setup: Void = {
        var traits = RimeTraits()
        rimeStructInit(&traits)
        traits.min_log_level = 1
        "".withCString {
            traits.log_dir = $0
            rime_get_api_stdbool()!.pointee.setup!(&traits)
        }
    }()

    public static func compile(source: URL, workspace: URL) throws {
        _ = setup
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        let build = source.appendingPathComponent("build")
        let api = rime_get_api_stdbool()!.pointee
        var traits = RimeTraits()
        rimeStructInit(&traits)
        try source.path.withCString { shared in
            try workspace.path.withCString { user in
                try build.path.withCString { compiled in
                    traits.shared_data_dir = shared
                    traits.user_data_dir = user
                    traits.prebuilt_data_dir = compiled
                    traits.staging_dir = compiled
                    api.deployer_initialize!(&traits)
                    guard api.deploy!(), RimePaths.isDictionaryReady(at: source) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
            }
        }
    }
}
