import Foundation

/// Every refused edit leaves the project exactly as it was.
public enum EditError: Error, Equatable, Sendable {
    case staleRevision(expected: RevisionID, received: RevisionID)
    case unknownSegment(SegmentID)
    case unknownTakeGroup(TakeGroupID)
    case unknownTake(SegmentID)
    case unknownWord(WordID)
    case unknownRequirement(RequirementID)
    case unknownVersion(VersionID)
    case unknownHook
    case invalidRange(SegmentID)
    case notInCut(SegmentID)
    case outOfBounds(String)
    /// The interface asks the creator to unlock the moment first.
    case protected(SegmentID)
    /// An automatic edit tried to reverse something the creator decided.
    case creatorDecided(SegmentID)
    case cutsThroughWord(WordID)
    case breaksPreserve(SegmentID)
    case wouldRemoveEverything
    case manualOnly(String)
    case unsupportedOperation(String)
    case malformedProposal(String)
    case nothingToUndo
    case nothingToRedo
    /// The version has been saved as a file. Make another version to change it.
    case versionIsSaved(VersionID)
    case noBrief
    case notManuallyCheckable(RequirementID)
    case invalidMaterial(String)
    case invalidProject(String)
}
