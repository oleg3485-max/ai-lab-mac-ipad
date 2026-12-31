import MLX
import Foundation
enum MuseKVCommitCheck {
    static func checkedAllocation(rank:Int,offset:Int,baseline:Int,logical:Int,guardCheck:(String,UInt64)throws->Void,audit:(String,[String:Any])throws->Void)throws {
        try guardCheck("kv_commit_before_sync",0)
        let before=Memory.snapshot();MuseDual.sync();let after=Memory.snapshot()
        guard (0...2).contains(rank)else{throw MuseKVAllocationProof.Fault.invalid}
        let allocated=try MuseKVAllocationProof.allocatedBytes(layers:[24,18,10][rank],offset:offset)
        try audit("kv_commit_allocation_before_verify",["rank":rank,"offset":offset,"baseline":baseline,"logical":logical,"expectedAllocated":allocated,"beforeActive":before.activeMemory,"beforeCache":before.cacheMemory,"actualActive":after.activeMemory,"actualCache":after.cacheMemory,"actualDelta":after.activeMemory-baseline,"pageBytes":MuseKVAllocationProof.pageBytes])
        _=try MuseKVAllocationProof.verify(rank:rank,offset:offset,weightBaseline:baseline,active:after.activeMemory,cache:after.cacheMemory,reportedRetained:logical)
        try guardCheck("kv_commit_after_sync",0)
    }
}
