// The Tasks screen's doing words, kept beside Verb (in Labels.swift) as an extension so that file stays as it is.
import Foundation

extension Verb {
    static let tasks = "Tasks"
    static let newProject = "New project"
    static let addStep = "Add step"
    static let addAfter = "Add after"
    static let addBeside = "Add beside"
    static let sortWithAI = "Sort with AI"
    static let sorting = "Sorting…"
    static let planWithAI = "Plan it with AI"
    static let apply = "Apply"
    static let makeItAProject = "Make it a project"
    static let notAProject = "Not a project"
    static let removeFromProject = "Remove from project"
    static let undoDone = "Undo done"
    /// A step not started yet, to Doing now.
    static let start = "Start"
    /// A step in progress, back to not started.
    static let pause = "Pause"
    /// A step still waiting on others, to Doing now all the same.
    static let startAnyway = "Start anyway"
    static let notStarted = "Not started"
}
