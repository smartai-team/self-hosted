import AppKit
import Carbon

/// All AppleScript source is bundled. Task text, message identities and draft bodies are Apple event data.
enum MailDraft {
    static let source = """
    on runOperation(operationName, windowNumber, expectedID, draftBody)
        with timeout of 6 seconds
            tell application "/System/Applications/Mail.app"
                set chosenViewer to missing value
                repeat with v in message viewers
                    if (id of window of v) as text is windowNumber then set chosenViewer to v
                end repeat
                if chosenViewer is missing value then error "Choose a Mail message viewer." number -2700
                set picked to selected messages of chosenViewer
                if (count of picked) is not 1 then error "Select one message in this Mail window." number -2700
                set original to item 1 of picked
                set identityText to ((id of original) as text) & ":" & (message id of original)
                if operationName is "read" then
                    set sample to (content of original) as text
                    if length of sample > 3000 then set sample to text 1 thru 3000 of sample
                    return {identityText, sample}
                end if
                if operationName is not "draft" or expectedID is not identityText then error "The selection changed." number -2700
                set newReply to reply original without opening window and reply to all
                set content of newReply to draftBody
                save newReply
                set visible of newReply to true
                return {identityText, "draft"}
            end tell
        end timeout
    end runOperation
    """
    static func invoke(window: UInt32, expected: String? = nil, body: String = "") throws -> [String] {
        return try execute(source: source, values: [expected == nil ? "read" : "draft", String(window), expected ?? "", body],
            failure: expected == nil ? "Select one message in the chosen Mail viewer and try again." :
                "Mail could not confirm the draft. Check Drafts before retrying.")
    }

    static let textEditSource = """
    on runOperation(windowNumber, draftBody)
        with timeout of 5 seconds
            tell application "/System/Applications/TextEdit.app"
                set chosenDocument to document of window id (windowNumber as integer)
                if path of chosenDocument is not missing value then error "Choose an unsaved document."
                if (text of chosenDocument as string) is not "" then error "Choose an empty document."
                set text of chosenDocument to draftBody
                return {"document", "filled"}
            end tell
        end timeout
    end runOperation
    """

    static func fillEmptyDocument(window: UInt32, body: String) throws {
        _ = try execute(source: textEditSource, values: [String(window), body],
            failure: "TextEdit could not confirm the edit. Choose a blank, unsaved document.")
    }

    private static func execute(source: String, values: [String], failure: String) throws -> [String] {
        guard let script = NSAppleScript(source: source) else { throw WindowFailure.changed }
        let args = NSAppleEventDescriptor.list()
        for (index, value) in values.enumerated() {
            args.insert(NSAppleEventDescriptor(string: value), at: index + 1)
        }
        let call = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite),
            eventID: AEEventID(kASSubroutineEvent), targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        call.setParam(NSAppleEventDescriptor(string: "runoperation"), forKeyword: AEKeyword(keyASSubroutineName))
        call.setParam(args, forKeyword: AEKeyword(keyDirectObject))
        var error: NSDictionary?
        let result = script.executeAppleEvent(call, error: &error)
        if let error {
            let denied = (error[NSAppleScript.errorNumber] as? Int) == -1743
            throw NSError(domain: "SAT.MailDraft", code: 1, userInfo: [NSLocalizedDescriptionKey: denied
                ? "Allow Smart AI Teams to control the selected app in System Settings → Privacy & Security → Automation."
                : failure])
        }
        guard result.numberOfItems == 2, let id = result.atIndex(1)?.stringValue,
              let value = result.atIndex(2)?.stringValue, !id.isEmpty else { throw WindowFailure.changed }
        return [id, value]
    }
}
