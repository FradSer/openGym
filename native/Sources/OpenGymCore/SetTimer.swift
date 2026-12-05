import Foundation

extension WorkoutRepository {
    public func beginSetTimer(entryIndex: Int, setIndex: Int, now: Date = Date()) throws {
        guard let active=state.backup.active,active.entries.indices.contains(entryIndex),active.entries[entryIndex].sets.indices.contains(setIndex) else{throw GymError.invalidInput(GymLocalization.string("计时目标不存在"))}
        let entry=active.entries[entryIndex];var row=entry.sets[setIndex].raw
        try SetSemantics.validateModes(row,target:entry.raw["target"]?.object ?? [:])
        let mode=SetSemantics.mode(row,target:entry.raw["target"]?.object ?? [:])
        guard ["time","cardio"].contains(mode),row["sides"] == nil,row["done"]?.bool != true else{throw GymError.invalidInput(GymLocalization.string("此组不能启动计时"))}
        guard state.backup.raw["nativeSetTimer"] == nil || state.backup.raw["nativeSetTimer"] == .null else{throw GymError.invalidInput(GymLocalization.string("已有计时，请先完成或取消"))}
        guard now.timeIntervalSince1970.isFinite, now.timeIntervalSince1970*1000 >= (active.start ?? 0) else{throw GymError.invalidInput(GymLocalization.string("计时开始时间无效"))}
        let id=UUID().uuidString;row["nativeSetID"] = .string(id);row["mode"] = .string(mode)
        let planned=mode=="time" ? (row["sec"]?.number ?? row["seconds"]?.number ?? row["durationSec"]?.number ?? 30) : (row["min"]?.number ?? 10)*60
        guard planned.isFinite,planned>0,planned<=86_400 else{throw GymError.invalidInput(GymLocalization.string("计划计时须为1秒至24小时"))}
        var next=state;var workout=active.raw;var entries=workout["entries"]!.array!;var value=entries[entryIndex].object!;var sets=value["sets"]!.array!
        sets[setIndex] = .object(row);value["sets"] = .array(sets);entries[entryIndex] = .object(value);workout["entries"] = .array(entries)
        next.backup.raw["active"] = .object(workout)
        next.backup.raw["nativeSetTimer"] = .object(["workoutID":.string(active.id),"setID":.string(id),"runningSince":.number(now.timeIntervalSince1970*1000),"elapsedMs":.number(0),"plannedSec":.number(planned),"mode":.string(mode)])
        try commit(next)
    }
    public func setTimerElapsed(now: Date = Date()) -> Double {
        guard let timer=state.backup.raw["nativeSetTimer"]?.object else{return 0}
        let base=timer["elapsedMs"]?.number ?? 0
        let running=timer["runningSince"]?.number.map{max(0,now.timeIntervalSince1970*1000-$0)} ?? 0
        return min(86_400,max(0,(base+running)/1000))
    }
    public func pauseSetTimer(now: Date = Date()) throws {
        guard var timer=state.backup.raw["nativeSetTimer"]?.object else{throw GymError.invalidInput(GymLocalization.string("没有计时"))}
        timer["elapsedMs"] = .number(setTimerElapsed(now:now)*1000);timer["runningSince"] = .null
        var next=state;next.backup.raw["nativeSetTimer"] = .object(timer);try commit(next)
    }
    public func resumeSetTimer(now: Date = Date()) throws {
        guard var timer=state.backup.raw["nativeSetTimer"]?.object else{throw GymError.invalidInput(GymLocalization.string("没有计时"))}
        guard timer["runningSince"]?.number == nil else{return}
        timer["runningSince"] = .number(now.timeIntervalSince1970*1000)
        var next=state;next.backup.raw["nativeSetTimer"] = .object(timer);try commit(next)
    }
    public func cancelSetTimer() throws {
        var next=state;next.backup.raw["nativeSetTimer"] = .null;try commit(next)
    }
    public func finishSetTimer(now: Date = Date()) throws {
        guard let timer=state.backup.raw["nativeSetTimer"]?.object,let active=state.backup.active,timer["workoutID"]?.string==active.id,let setID=timer["setID"]?.string else{throw GymError.invalidInput(GymLocalization.string("计时不属于当前训练，请取消旧计时"))}
        var matches:[(Int,Int)]=[]
        for (ei,entry) in active.entries.enumerated(){for (si,set) in entry.sets.enumerated() where set.raw["nativeSetID"]?.string==setID{matches.append((ei,si))}}
        guard matches.count==1 else{throw GymError.invalidInput(GymLocalization.string("计时组已删除或身份冲突，未写入其他组"))}
        let (ei,si)=matches[0];var row=active.entries[ei].sets[si].raw
        guard row["done"]?.bool != true else{throw GymError.invalidInput(GymLocalization.string("此组已经完成，请取消旧计时"))}
        let seconds=setTimerElapsed(now:now).rounded()
        guard seconds>=1,seconds<=86_400,now.timeIntervalSince1970*1000 >= (active.start ?? 0) else{throw GymError.invalidInput(GymLocalization.string("计时尚不足一秒或时间无效"))}
        let mode=SetSemantics.mode(row,target:active.entries[ei].raw["target"]?.object ?? [:])
        guard mode==timer["mode"]?.string,["time","cardio"].contains(mode) else{throw GymError.invalidInput(GymLocalization.string("计时期间组模式已改变"))}
        if mode=="time"{row["sec"] = .number(seconds)}else{row["min"] = .number(seconds/60)}
        try SetSemantics.validate(row,completed:true)
        let stamp=now.timeIntervalSince1970*1000;row["done"] = .bool(true);row["at"] = .number(stamp)
        var next=state;var workout=active.raw;var entries=workout["entries"]!.array!;var entry=entries[ei].object!;var sets=entry["sets"]!.array!
        sets[si] = .object(row);entry["sets"] = .array(sets);entries[ei] = .object(entry);workout["entries"] = .array(entries)
        next.backup.raw["active"] = .object(workout);next.backup.raw["nativeSetTimer"] = .null
        next.restDeadline=stamp+min(3600,max(0,row["restSec"]?.number ?? next.backup.raw["restSec"]?.number ?? 90))*1000
        try commit(next)
    }
}
