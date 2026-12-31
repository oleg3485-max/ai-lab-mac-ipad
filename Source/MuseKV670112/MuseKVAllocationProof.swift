import Darwin
struct MuseKVAllocationProof {
    static var pageBytes:Int { Int(getpagesize()) }
    static func allocatedBytes(layers:Int,offset:Int)throws->Int {
        let page=pageBytes;guard [24,18,10].contains(layers),(0...320).contains(offset),page==16384 else{throw Fault.invalid};let one=offset*1024;let rounded=one>page ? ((one+page-1)/page)*page : one;return 2*layers*rounded
    }
    static func verify(rank: Int, offset: Int, weightBaseline: Int, active: Int, cache: Int, reportedRetained: Int) throws -> Int {
        guard (0...2).contains(rank), (0...320).contains(offset), weightBaseline >= 0 else {
            throw Fault.invalid
        }
        
        let layers = [24, 18, 10][rank]
        let expected = layers * offset * 2048
        
        let (sum, overflow) = weightBaseline.addingReportingOverflow(try allocatedBytes(layers:layers,offset:offset))
        guard !overflow, reportedRetained == expected, active == sum, cache == 0 else { throw Fault.invalid }
        
        return expected
    }
    enum Fault: Error { case invalid }
}


