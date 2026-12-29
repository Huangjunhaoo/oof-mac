import Foundation

// Read the eight built-in takes and compatible local copies. Older installs
// may have higher resolution WAVs in the original cache. Never modify it.
enum FieldBank {
    private enum Problem: Error { case invalid }
    private static let fm = FileManager.default
    private static let cache = URL.applicationSupportDirectory
        .appending(path: "Sprout/NativeOdd", directoryHint: .isDirectory)
    #if CHECK
    private static let bundled:URL? = URL(fileURLWithPath:"NativeOdd",isDirectory:true)
    #else
    private static let bundled = Bundle.main.resourceURL?.appendingPathComponent("NativeOdd")
    #endif
    static func installed(_ id: Int) -> URL? {
        guard World.fieldIDs.contains(id) else { return nil }
        for folder in (Factory.isolatedTest ? [bundled]:[cache, bundled]).compactMap({ $0 }) {
            for ext in ["wav", "mp3"] {
                let file = folder.appendingPathComponent("\(id).\(ext)")
                if fm.isReadableFile(atPath: file.path) { return file }
            }
        }
        return nil
    }

    // These five Tef ensemble takes were packaged as two 7/8 bars at
    // 130 BPM. Their original 48 kHz MP3 decodes are 15 frames shorter.
    // Never relax the length comparison for a private WAV or another take.
    static func sameTake(_ refs:[String], _ lengths:[Int], _ bank:Bank) -> Bool {
        guard refs.count == 1, lengths.count == 1, bank.files.count == 1,
              bank.paths.count == 1, bank.importGrid == nil,
              let id = Int(refs[0].dropFirst(5)), (381440...381444).contains(id),
              refs[0] == "@odd/\(id)", let file = installed(id), file.path == bank.paths[0],
              bank.files[0].native != nil, bank.files[0].sr == 48000 else { return false }
        let pair = (lengths[0], bank.files[0].n)
        if file.pathExtension == "mp3" { return pair == (155077,155062) }
        return file == bundled?.appendingPathComponent("\(id).wav") && pair == (155062,155077)
    }

    // Sandboxed AVAudioFile installations may lack an MP3 decoder.
    // Decode to temporary PCM only for the duration of the read.
    static func withPCM<T>(_ input:URL,seconds:Double=472,_ use:(URL) throws->T) throws->T{
        guard input.pathExtension.lowercased()=="mp3",let ff=World.decoder else{return try use(input)}
        let tmp=fm.temporaryDirectory.appendingPathComponent("OOF-\(UUID().uuidString).wav")
        defer{try? fm.removeItem(at:tmp)}
        let p=Process()
        p.executableURL=ff
        p.arguments=["-nostdin","-v","error","-protocol_whitelist","file","-f","mp3","-i",input.path,
                     "-map","0:a:0","-t",String(seconds+1),"-map_metadata","-1","-ar","48000","-c:a","pcm_f32le",tmp.path]
        p.standardError=FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus==0 else{throw Problem.invalid}
        return try use(tmp)
    }

}
