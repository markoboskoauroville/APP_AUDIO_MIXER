// Source.swift (AAM-MM1): a virtual CoreMIDI source of the test's own. "AAM test ..." is a name only the bench listens to.
//   Source <name>      a line "<status> <data1> <data2>" on the standard input is sent; ends with the input
import CoreMIDI
import Foundation
var client = MIDIClientRef(0), source = MIDIEndpointRef(0)
guard MIDIClientCreate("AAM test" as CFString, nil, nil, &client) == noErr,
      MIDISourceCreateWithProtocol(client, CommandLine.arguments[1] as CFString, ._1_0, &source) == noErr else { print("no source"); exit(1) }
print("ready"); fflush(stdout)
DispatchQueue.global().async {
    while let l = readLine() {
        let b = l.split(separator: " ").compactMap { UInt32($0) }
        guard b.count == 3 else { continue }
        var list = MIDIEventList(), word: UInt32 = 0x2000_0000 | b[0] << 16 | b[1] << 8 | b[2]
        let p = MIDIEventListInit(&list, ._1_0)
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, p, 0, 1, &word)
        print(MIDIReceivedEventList(source, &list)); fflush(stdout)
    }
    exit(0)
}
RunLoop.main.run()
