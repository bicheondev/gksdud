import Foundation
import Carbon

// A fresh TIS connection avoids stale input-method history in the long-running app.
var signal: UInt8 = 0
let arguments = CommandLine.arguments
 guard arguments.count == 2, read(STDIN_FILENO, &signal, 1) == 1,
      let list = TISCreateInputSourceList([kTISPropertyInputSourceID as String: arguments[1]] as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource],
      let source = list.first else { exit(1) }
exit(TISSelectInputSource(source) == noErr ? 0 : 1)
