import Foundation

/// Prints the hardware serial for a BSD disk name. Used by the format script
/// so the elevated re-check can read the same IORegistry serial as the app.
@main
enum SerialTool {
    static func main() {
        let args = CommandLine.arguments
        guard args.count == 2 else {
            FileHandle.standardError.write(Data("usage: wipeout-id diskN\n".utf8))
            exit(2)
        }
        let name = args[1].replacingOccurrences(of: "/dev/", with: "")
        print(DiskScanner.hardwareSerial(bsdName: name))
    }
}
