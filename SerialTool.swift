import Foundation

/// Prints the hardware serial or vendor for a BSD disk name. Used by the format
/// script so the elevated re-check can read the same IORegistry identity as the app.
@main
enum SerialTool {
    static func main() {
        let args = CommandLine.arguments
        if args.count == 3, args[1] == "vendor" {
            let name = args[2].replacingOccurrences(of: "/dev/", with: "")
            print(DiskScanner.hardwareVendor(bsdName: name))
            return
        }
        guard args.count == 2 || args.count == 3 else {
            FileHandle.standardError.write(Data("usage: wipeout-id diskN [protocol]\n       wipeout-id vendor diskN\n".utf8))
            exit(2)
        }
        let name = args[1].replacingOccurrences(of: "/dev/", with: "")
        let protocolName = args.count == 3 ? args[2] : ""
        print(DiskScanner.hardwareSerial(bsdName: name, busProtocol: protocolName))
    }
}
