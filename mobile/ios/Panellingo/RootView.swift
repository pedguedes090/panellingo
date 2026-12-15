import SwiftData
import SwiftUI

/// Owns the objects that must live for the whole app: the SwiftData container,
/// the on-device translation session and the page processor.
struct RootView: View {
    @StateObject private var translationHost = TranslationHost()
    @StateObject private var processor = SheetProcessor()

    var body: some View {
        LibraryView()
            .environmentObject(translationHost)
            .environmentObject(processor)
            // The only place a TranslationSession is available. Everything that
            // needs a translation waits on the host, which this drains; the host
            // invalidates its configuration to make this run again.
            .translationTask(translationHost.configuration) { session in
                await translationHost.run(session: session)
            }
    }
}
