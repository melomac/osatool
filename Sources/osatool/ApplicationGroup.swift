import Foundation
import Security

/**
 The application group of the tool: a folder that the system lets
 several programs of one developer share. An application that reads
 scripts with this library keeps its learned terminology there, and
 the tool then keeps its own in the same file, so that both know the
 same words.

 ```
 ~/Library/Group Containers/<group>/Library/Application Support/terminology.json
 ```

 The tool uses the folder of a group only when these two are true:

 ```
 the signature of the tool claims the group    the entitlement `com.apple.security.application-groups`
 the group starts with the team of the tool    `<team>.<name>`, with the team of the signature
 ```

 The system then lets the tool read and write the folder, and asks the
 user nothing. Any other program gets a refusal, or the user gets a
 question each time. So a tool that is not signed, or that another
 team signed, keeps its own file (see `Streams.standard`).

 **The folder** may not be there: no application of the group ran
 yet.

 ```
 a command that reads the file    the folder must be there: nothing is made, and the tool
                                  reads its own file
 `learn`                          the system makes the folder, and the tool saves in it: an
                                  application that comes later finds the file
 ```

 The tool goes into the folder through the function of the system for
 it (`containerURL(forSecurityApplicationGroupIdentifier:)`), which
 makes the folder that is not there. The system refuses a folder that
 the tool makes there itself, and it refuses the files of a folder
 that another program made until the tool has called the function.
 */
enum ApplicationGroup {
    /** The entitlement that lists the groups of a program. */
    static let entitlement = "com.apple.security.application-groups"

    /** Where the file of learned terminology is, in the folder of a group. */
    static let terminologyPath = "Library/Application Support/terminology.json"

    /**
     The file of learned terminology in the folder of the group of
     the tool, or `nil` when the tool has no group that it can use.
     The file may not be there yet: `learn` makes it.

     - `making`: true for `learn`: the system makes the folder of the
       group when it is not there. False for a command that reads the
       file: the folder must be there.

     `isNew` tells that this call made the folder.
     */
    static func terminologyFile(making: Bool) -> (file: URL, isNew: Bool)? {
        let claimed = self.claimedGroups()
        // Most tools claim no group: nothing else is asked.
        guard !claimed.isEmpty else {
            return nil
        }
        let containers = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers", isDirectory: true)
        guard let group = self.group(claimed: claimed, team: self.teamIdentifier, containers: containers, needsFolder: !making) else {
            return nil
        }
        let wasThere = self.isFolder(containers.appendingPathComponent(group, isDirectory: true))
        // The system tells where the folder is, lets the tool into it, and makes it when it is not there.
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group), self.isFolder(folder) else {
            return nil
        }
        return (folder.appendingPathComponent(self.terminologyPath), !wasThere)
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return unsafe FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
    }

    /**
     The first group that the tool can use: see the type.

     - `claimed`: the groups that the signature claims.
     - `team`: gives the team of the signature. It is asked one time,
       and only for a group that can be the one: it takes longer than
       the rest.
     - `containers`: the folder that has the folder of each group.
     - `needsFolder`: true when a group whose folder is not there
       cannot be used.
     */
    static func group(claimed: [String], team: () -> String?, containers: URL, needsFolder: Bool) -> String? {
        var known: String??
        for group in claimed where !group.isEmpty && !group.contains("/") {
            guard !needsFolder || self.isFolder(containers.appendingPathComponent(group, isDirectory: true)) else {
                continue
            }
            if known == nil {
                known = .some(team())
            }
            guard let team = known ?? nil, !team.isEmpty else {
                return nil
            }
            if group.hasPrefix(team + ".") {
                return group
            }
        }
        return nil
    }

    /** The groups that the signature of the running tool claims. */
    static func claimedGroups() -> [String] {
        guard let task = SecTaskCreateFromSelf(nil) else {
            return []
        }
        return SecTaskCopyValueForEntitlement(task, self.entitlement as CFString, nil) as? [String] ?? []
    }

    /** The team that signed the running tool, or `nil` for a tool that no team signed. */
    static func teamIdentifier() -> String? {
        var code: SecCode?
        guard unsafe SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code else {
            return nil
        }
        var file: SecStaticCode?
        guard unsafe SecCodeCopyStaticCode(code, SecCSFlags(), &file) == errSecSuccess, let file else {
            return nil
        }
        var information: CFDictionary?
        guard unsafe SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess else {
            return nil
        }
        return (information as? [CFString: Any])?[kSecCodeInfoTeamIdentifier] as? String
    }
}
