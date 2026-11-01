import Foundation
import OpenGymCore

@main struct OpenGymCLI {
    static func main() {
        do { try run(Array(CommandLine.arguments.dropFirst())) }
        catch { FileHandle.standardError.write(Data("错误：\(error.localizedDescription)\n".utf8)); exit(1) }
    }
    static func run(_ args: [String]) throws {
        guard args.count >= 2 else {
            print("用法：opengym <state-file> status|demo|import <backup.json>|export <backup.json>")
            return
        }
        let repo = try WorkoutRepository(fileURL: URL(fileURLWithPath: args[0]))
        switch args[1] {
        case "status":
            print("单位：\(repo.state.backup.unit)，历史训练：\(repo.state.backup.workouts.count)，进行中：\(repo.state.backup.active?.name ?? "无")，剩余休息：\(repo.restRemaining()) 秒")
        case "import":
            guard args.count == 3 else { throw GymError.invalidInput("请提供 JSON 备份路径") }
            try repo.importBackup(Data(contentsOf: URL(fileURLWithPath: args[2])))
            print("已导入 \(repo.state.backup.workouts.count) 条训练；未知 JSON 字段保留。")
        case "export":
            guard args.count == 3 else { throw GymError.invalidInput("请提供新导出路径") }
            let url = URL(fileURLWithPath: args[2])
            guard !FileManager.default.fileExists(atPath: url.path) else { throw GymError.invalidInput("导出目标已存在，拒绝覆盖") }
            try repo.exportBackup().write(to: url, options: .atomic)
            print("已导出。")
        case "demo":
            guard repo.state.backup.workouts.isEmpty, repo.state.backup.active == nil else { throw GymError.invalidInput("演示只允许空存档，避免污染已有数据") }
            let now = Date()
            try repo.startWorkout(name: "模拟训练（非真实健康数据）", exerciseIDs: ["0025"], now: now)
            try repo.addSet(entryIndex: 0, weight: 60, reps: 8)
            try repo.completeSet(entryIndex: 0, setIndex: 0, now: now.addingTimeInterval(60))
            let restored = try WorkoutRepository(fileURL: URL(fileURLWithPath: args[0]))
            guard restored.state.backup.active?.completedSetCount == 1 else { throw GymError.corruptStore }
            try restored.finishWorkout(now: now.addingTimeInterval(90))
            print("通过：开始 → 录组 → 落盘 → 新实例恢复 → 完成（1 条历史）。")
        default: throw GymError.invalidInput("未知命令")
        }
    }
}
