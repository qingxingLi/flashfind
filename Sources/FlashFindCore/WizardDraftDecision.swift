import Foundation

public enum WizardDraftDecision {

    public static func mayAdoptLiveSession(generation: Int, currentGeneration: Int,
                                           selectedSourceID: String?, sourceID: String,
                                           liveStillRegistered: Bool, liveReady: Bool) -> Bool {
        generation == currentGeneration
            && selectedSourceID == sourceID
            && liveStillRegistered
            && liveReady
    }

    public static func mayCommit(generation: Int, currentGeneration: Int,
                                 draftStillMatchesCommitted: Bool) -> Bool {
        generation == currentGeneration && draftStillMatchesCommitted
    }

    public static func shouldReleaseSettling(generation: Int, currentGeneration: Int) -> Bool {
        generation == currentGeneration
    }
}
