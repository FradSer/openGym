import Foundation
import Testing
@testable import OpenGymCore

// Ported from frontend/src/lib export-csv.test.js, import-csv*.test.js, import-effort.test.js,
// import-reimport.test.js, import-match.test.js, import-name-bodypart.test.js and
// measurements-csv.test.js. A small injected catalogue stands in for the 5,632-exercise one so
// the tests exercise the real matching rules without reading generated assets.

private let catalogue: [CSVCatalogueExercise] = [
    .init(id: "0025", name: "barbell bench press"), .init(id: "0043", name: "barbell squat"),
    .init(id: "0032", name: "deadlift"), .init(id: "0027", name: "barbell row"),
    .init(id: "0047", name: "incline barbell bench press"), .init(id: "0042", name: "front squat"),
    .init(id: "0085", name: "romanian deadlift"), .init(id: "0739", name: "lever leg press"),
    .init(id: "0586", name: "lying leg curl"), .init(id: "0599", name: "seated leg curl"),
    .init(id: "2330", name: "lat pulldown"), .init(id: "0091", name: "overhead press"),
    .init(id: "0294", name: "dumbbell biceps curl"), .init(id: "0334", name: "dumbbell lateral raise"),
    .init(id: "0463", name: "plank"), .init(id: "3666", name: "treadmill running"),
    .init(id: "1372", name: "standing calf raise"), .init(id: "1760", name: "dumbbell goblet squat"),
    .init(id: "0534", name: "kettlebell goblet squat"), .init(id: "2141", name: "elliptical"),
    .init(id: "0128", name: "battle ropes"), .init(id: "0203", name: "face pull"),
    .init(id: "0031", name: "barbell curl"), .init(id: "0292", name: "dumbbell row"),
    .init(id: "2461", name: "clamshell"), .init(id: "0748", name: "smith bench press"),
]

// CSVExportSet has a no-arg init; fixtures set their fields explicitly.
private func exportSet(w: Double? = nil, r: Double? = nil, done: Bool = true,
                       phase: String? = nil, rpe: Double? = nil, rir: Double? = nil,
                       sec: Double? = nil, min: Double? = nil, speed: Double? = nil,
                       incline: Double? = nil, failure: Bool? = nil) -> CSVExportSet {
    var s = CSVExportSet()
    s.w = w; s.r = r; s.done = done; s.phase = phase; s.rpe = rpe; s.rir = rir
    s.sec = sec; s.min = min; s.speed = speed; s.incline = incline; s.failure = failure
    return s
}

struct CSVTransferTests {
    // MARK: csvField / formula injection (export-csv.test.js)
    @Test func csvFieldQuotesRFC4180() {
        #expect(CSVTransfer.csvField("plain") == "plain")
        #expect(CSVTransfer.csvField("a, b") == "\"a, b\"")
        #expect(CSVTransfer.csvField("say \"hi\"") == "\"say \"\"hi\"\"\"")
        #expect(CSVTransfer.csvField("two\nlines") == "\"two\nlines\"")
        #expect(CSVTransfer.csvField(" padded ") == "\" padded \"")
        #expect(CSVTransfer.csvField(nil) == "")
        #expect(CSVTransfer.csvField("62.5") == "62.5")
    }
    @Test func csvFieldNeutralizesFormulaButKeepsNegativeNumbers() {
        #expect(CSVTransfer.csvField("=1+1") == "'=1+1")
        #expect(CSVTransfer.csvField("@cmd") == "'@cmd")
        #expect(CSVTransfer.csvField("+SUM(1)") == "'+SUM(1)")
        #expect(CSVTransfer.csvField("-5") == "-5")
        #expect(CSVTransfer.dropFormulaGuard("'=1+1", own: true) == "=1+1")
        #expect(CSVTransfer.dropFormulaGuard("'=1+1", own: false) == "'=1+1")
    }

    // MARK: parseCSV (import-csv.js parseCSV)
    @Test func parseCSVHandlesQuotesNewlinesBOMAndCRLF() {
        let rows = CSVTransfer.parseCSV("\u{FEFF}exercise,notes,weight\r\n\"Press, Bench\",\"Line 1\nLine \"\"2\"\"\",60\r\n")
        #expect(rows.count == 2)
        #expect(rows[0] == ["exercise", "notes", "weight"])
        #expect(rows[1] == ["Press, Bench", "Line 1\nLine \"2\"", "60"])
    }
    @Test func parseCSVChoosesSemicolonFromHeader() {
        let rows = CSVTransfer.parseCSV("\"Workout #\";\"Date\";\"Exercise Name\";\"Weight (kg)\";\"Reps\"\n1;\"2026-09-01 18:00:00\";\"Bench Press\";\"62,5\";8\n")
        #expect(rows[0].count == 5)
        #expect(rows[1][3] == "62,5")
    }
    @Test func parseCSVDropsBlankLines() {
        #expect(CSVTransfer.parseCSV("a,b\n\n1,2\n\n") == [["a", "b"], ["1", "2"]])
    }

    // MARK: header mapping / source detection (import-csv.js mapHeader / detectSource)
    @Test func detectSourceRecognisesEachDialect() {
        #expect(CSVTransfer.detectSource(["date", "exercise", "exercise_id", "set_type"]) == "openGym")
        #expect(CSVTransfer.detectSource(["date", "exercise", "est_1rm_kg"]) == "GymMane")
        #expect(CSVTransfer.detectSource(["title", "exercise_title", "set_index"]) == "Hevy")
        #expect(CSVTransfer.detectSource(["Date", "Exercise Name", "Set Order"]) == "Strong")
        #expect(CSVTransfer.detectSource(["Date", "Exercise", "Category", "Weight Unit"]) == "FitNotes")
        #expect(CSVTransfer.detectSource(["Date", "Exercise", "Kind"]) == "FitNotes (iOS)")
        #expect(CSVTransfer.detectSource(["foo", "bar"]) == nil)
    }
    @Test func headerNormReadsHashAsNoAndPunctuationAsSpace() {
        #expect(CSVTransfer.norm("Workout #") == "workout no")
        #expect(CSVTransfer.norm("Weight (kg)") == "weight kg")
        #expect(CSVTransfer.norm("Start_Time") == "start time")
        #expect(CSVTransfer.mapHeader(["Weight (kg)", "Reps"])["weightKg"] == 0)
        #expect(CSVTransfer.mapHeader(["Workout #", "x"])["workoutNo"] == 0)
    }

    // MARK: date parsing (import-csv.js parseWhen)
    @Test func parseWhenReadsISOAndSlashDates() {
        let iso = CSVTransfer.parseWhen("2020-12-30 18:51:52")
        #expect(iso?.day == "2020-12-30")
        #expect(iso?.milliseconds == 18 * 3_600_000 + 51 * 60_000)
        #expect(CSVTransfer.parseWhen("2024-03-07")?.milliseconds == nil)
        #expect(CSVTransfer.parseWhen("2024/03/07")?.day == "2024-03-07")
        #expect(CSVTransfer.parseWhen("2024.03.07")?.day == "2024-03-07")
        #expect(CSVTransfer.parseWhen("07/03/2024")?.day == "2024-03-07")   // day-first when ambiguous
    }
    @Test func parseWhenReadsLocalizedMonthNames() {
        let fr = ["20 janv. 2024": "2024-01-20", "12 févr. 2024": "2024-02-12", "3 mars 2024": "2024-03-03",
                  "8 avr. 2024": "2024-04-08", "14 mai 2024": "2024-05-14", "2 juin 2024": "2024-06-02",
                  "9 juil. 2024": "2024-07-09", "21 août 2024": "2024-08-21", "5 sept. 2024": "2024-09-05",
                  "7 oct. 2024": "2024-10-07", "11 nov. 2024": "2024-11-11", "23 déc. 2024": "2024-12-23"]
        for (input, day) in fr { #expect(CSVTransfer.parseWhen(input)?.day == day) }
        #expect(CSVTransfer.parseWhen("2 juillet 2024")?.day == "2024-07-02")
        #expect(CSVTransfer.parseWhen("2 giugno 2024")?.day == "2024-06-02")
        #expect(CSVTransfer.parseWhen("2 luglio 2024")?.day == "2024-07-02")
        #expect(CSVTransfer.parseWhen("4 maart 2024")?.day == "2024-03-04")
        #expect(CSVTransfer.parseWhen("4 mrt. 2024")?.day == "2024-03-04")
        #expect(CSVTransfer.parseWhen("18 Sep 2022, 10:30")?.day == "2022-09-18")
        #expect(CSVTransfer.parseWhen("Aug 8, 2026")?.day == "2026-08-08")
        #expect(CSVTransfer.parseWhen("1 blah 2024") == nil)
        #expect(CSVTransfer.parseWhen("") == nil)
    }
    @Test func parseWhenRefusesImpossibleDates() {
        for s in ["0001-01-01", "9999-12-31", "2026-02-31", "2026-13-45", "31/02/2024", "2024-03-07 25:00"] {
            #expect(CSVTransfer.parseWhen(s) == nil)
        }
        #expect(CSVTransfer.parseWhen("2024-02-29") == CSVWhen(day: "2024-02-29", milliseconds: nil))
    }

    // MARK: exercise matching (import-match.test.js)
    @Test func curatedAliasesResolveToCatalogue() {
        #expect(CSVTransfer.matchExercise("Bench Press", catalogue: catalogue) == "0025")
        #expect(CSVTransfer.matchExercise("Squat", catalogue: catalogue) == "0043")
        #expect(CSVTransfer.matchExercise("Barbell Row", catalogue: catalogue) == "0027")
        #expect(CSVTransfer.matchExercise("Deadlift", catalogue: catalogue) == "0032")
        #expect(CSVTransfer.matchExercise("Kettlebell Goblet Squat", catalogue: catalogue) == "0534")
        #expect(CSVTransfer.matchExercise("Dumbbell Goblet Squat", catalogue: catalogue) == "1760")
        #expect(CSVTransfer.matchExercise("Lying Leg Curl", catalogue: catalogue) == "0586")
        #expect(CSVTransfer.matchExercise("Seated Leg Curl", catalogue: catalogue) == "0599")
        #expect(CSVTransfer.matchExercise("Face Pull", catalogue: catalogue) == "0203")
        #expect(CSVTransfer.matchExercise("Battle Ropes", catalogue: catalogue) == "0128")
        #expect(CSVTransfer.matchExercise("Clamshell", catalogue: catalogue) == "2461")
    }
    @Test func wordBagIgnoresOrderAndRefusesToGuess() {
        #expect(CSVTransfer.matchExercise("Squat (Barbell)", catalogue: catalogue) ==
                CSVTransfer.matchExercise("Barbell Squat", catalogue: catalogue))
        #expect(CSVTransfer.matchExercise("Some Movement I Invented", catalogue: catalogue) == nil)
        #expect(CSVTransfer.matchExercise("", catalogue: catalogue) == nil)
        // smith machine must be rewritten before the generic machine -> lever rule.
        #expect(CSVTransfer.wordsOf("Bench Press (Smith Machine)").contains("smith"))
    }
    @Test func hevyTitleMapWinsOverWordBag() {
        let one = [CSVCatalogueExercise(id: "0410", name: "dumbbell bulgarian split squat")]
        let titles = ["bulgarian split squat (dumbbell)": "0410"]
        #expect(CSVTransfer.matchExercise("Bulgarian Split Squat (Dumbbell)", catalogue: one, hevyTitles: titles, source: "Hevy") == "0410")
    }

    // MARK: body part from name (import-name-bodypart.test.js)
    @Test func bpFromNameReadsGripAsModifierNotMovement() {
        #expect(CSVTransfer.bpFromName("chest supported t row neutral grip") == "back")
        #expect(CSVTransfer.bpFromName("wide grip lat pulldown") == "back")
        #expect(CSVTransfer.bpFromName("close grip bench press") == "chest")
        #expect(CSVTransfer.bpFromName("grip trainer") == "lower arms")
    }
    @Test func bpFromNameKeepsCurlsAndDeadliftsApart() {
        #expect(CSVTransfer.bpFromName("wrist curl") == "lower arms")
        #expect(CSVTransfer.bpFromName("barbell reverse curl") == "lower arms")
        #expect(CSVTransfer.bpFromName("hammer curl") == "upper arms")
        #expect(CSVTransfer.bpFromName("lying leg curl") == "upper legs")
        #expect(CSVTransfer.bpFromName("romanian deadlift") == "upper legs")
        #expect(CSVTransfer.bpFromName("stiff leg deadlift") == "upper legs")
        #expect(CSVTransfer.bpFromName("rdl") == "upper legs")
        #expect(CSVTransfer.bpFromName("deadlift") == "back")
        #expect(CSVTransfer.bpFromName("standing calf raise") == "lower legs")
        #expect(CSVTransfer.bpFromName("something unheard of") == nil)
    }
    @Test func bpFromNameNormalizesHyphensUnderscoresSlashes() {
        #expect(CSVTransfer.bpFromName("stiff-legged deadlift") == "upper legs")
        #expect(CSVTransfer.bpFromName("straight-leg deadlift") == "upper legs")
        #expect(CSVTransfer.bpFromName("stiff_leg deadlift") == "upper legs")
        #expect(CSVTransfer.bpFromName("chest-supported row") == "back")
        #expect(CSVTransfer.bpFromName("chest/supported row") == "back")
        #expect(CSVTransfer.bpFromName("sit-up") == "waist")
    }
    @Test func prototypeCategoryYieldsNoBodyPart() {
        #expect(CSVTransfer.categoryBodyParts["__proto__"] == nil)
        #expect(CSVTransfer.categoryBodyParts["constructor"] == nil)
        #expect(CSVTransfer.categoryBodyParts["chest"] == "chest")
    }

    // MARK: effort / RIR (import-effort.test.js)
    @Test func effortBlankIsUnratedZeroRpeDroppedZeroRirKept() throws {
        let p = try CSVTransfer.parseWorkoutCSV([
            "Date,Exercise,Weight,Reps,RPE,RIR",
            "2026-01-12,Bench Press,60,10,8,",
            "2026-01-12,Bench Press,60,6,,0",
            "2026-01-12,Bench Press,60,5,0,",
        ].joined(separator: "\n"), catalogue: catalogue)
        let sets = p.workouts.flatMap { $0.entries.flatMap(\.sets) }
        #expect(sets[0].rpe == 8 && sets[0].rir == nil)
        #expect(sets[1].rir == 0 && sets[1].rpe == nil)       // RIR 0 = taken to failure
        #expect(sets[2].rpe == nil && sets[2].rir == nil)     // a written-out 0 is not an RPE
        #expect(p.rpeSets == 1 && p.rirSets == 1)
    }
    @Test func effortCapsOverrunAndIgnoresJunk() throws {
        let p = try CSVTransfer.parseWorkoutCSV([
            "Date,Exercise,Weight,Reps,RPE",
            "2026-01-12,Bench Press,60,10,12",
            "2026-01-12,Bench Press,60,10,hard",
            "2026-01-12,Bench Press,60,10,-3",
        ].joined(separator: "\n"), catalogue: catalogue)
        let sets = p.workouts.flatMap { $0.entries.flatMap(\.sets) }
        #expect(sets[0].rpe == 10)                 // capped rather than dropped
        #expect(sets[1].rpe == nil && sets[2].rpe == nil)
        #expect(p.sets == 3 && p.rpeSets == 1)
    }
    @Test func rirWinsAndCardioGetsNoEffort() throws {
        let both = try CSVTransfer.parseWorkoutCSV(
            "Date,Exercise,Weight,Reps,RPE,RIR\n2026-01-12,Bench Press,60,10,8,2", catalogue: catalogue)
        let set = both.workouts[0].entries[0].sets[0]
        #expect(set.rir == 2 && set.rpe == nil)
        let cardio = try CSVTransfer.parseWorkoutCSV(
            "Date,Exercise,Distance,Distance Unit,Time,RPE\n2026-01-12,Running,5,km,00:30:00,7", catalogue: catalogue)
        let cs = cardio.workouts[0].entries[0].sets[0]
        #expect(cs.min == 30 && cs.rpe == nil)
        #expect(cardio.rpeSets == 0)
    }

    // MARK: unit conversion (import-csv.test.js / import-effort.test.js)
    @Test func weightConversionKeepsHundredthAndDropsUnitMarker() throws {
        let p = try CSVTransfer.parseWorkoutCSV(
            "Date,Exercise,Weight,Weight Unit,Reps\n2025-03-03,Squat,45,lbs,5", unit: "kg", catalogue: catalogue)
        #expect(p.workouts[0].entries[0].sets[0].w == 20.41)
        #expect(p.converted == true)
        #expect(p.workouts[0].entries[0].sets[0].u == nil)
        let back = try CSVTransfer.parseWorkoutCSV(
            "Date,Exercise,Weight,Weight Unit,Reps\n2025-03-03,Squat,20.41,kg,5", unit: "lb", catalogue: catalogue)
        #expect(back.workouts[0].entries[0].sets[0].w == 45)
    }
    @Test func mixedUnitsConvertPerRowAndDecimalCommaReadsAsPoint() throws {
        let p = try CSVTransfer.parseWorkoutCSV([
            "Date,Exercise,Weight,Weight Unit,Reps",
            "2024-03-07,Squat,50,kg,5",
            "2024-03-08,Squat,100,lbs,5",
            "2024-03-09,Squat,\"52,5\",kg,5",
        ].joined(separator: "\n"), unit: "kg", catalogue: catalogue)
        #expect(p.mixedUnits == true)
        #expect(p.workouts[1].entries[0].sets[0].w == 45.36)
        #expect(p.workouts[2].entries[0].sets[0].w == 52.5)
    }

    // MARK: workout import dialects (import-csv.*.test.js)
    @Test func strongExportTakesDurationAsWorkoutLengthNotSetTime() throws {
        let csv = [
            "Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE",
            "2026-04-02 18:05:00,\"Upper A\",1h 5m,\"Bench Press (Barbell)\",1,60,8,0,0,\"\",\"Good day\",8",
            "2026-04-02 18:05:00,\"Upper A\",1h 5m,\"Plank\",1,0,0,0,60,\"\",\"Good day\",",
            "2026-04-05 17:00:00,\"Legs\",52m,\"Running (Treadmill)\",1,0,0,3,1200,\"\",\"\",",
        ].joined(separator: "\n")
        let p = try CSVTransfer.parseWorkoutCSV(csv, catalogue: catalogue)
        #expect(p.source == "Strong")
        #expect(p.skipped == 0)
        #expect(p.workouts.count == 2)
        let upper = p.workouts[0]
        #expect((upper.end - upper.start) / 60_000 == 65)
        #expect(upper.note == "Good day")
        #expect(upper.entries.flatMap(\.sets).allSatisfy { $0.min != 65 })
        let plank = upper.entries.first { $0.sets.first?.sec != nil }
        #expect(plank?.sets[0].sec == 60)               // a timed hold is seconds, not cardio
        #expect(p.workouts[1].entries[0].sets[0].min == 20)
        #expect(p.workouts[1].entries[0].sets[0].speed == 9)
    }
    @Test func strongSemicolonExportReadsSecondsAndMeters() throws {
        let csv = [
            "\"Workout #\";\"Date\";\"Workout Name\";\"Duration (sec)\";\"Exercise Name\";\"Set Order\";\"Weight (kg)\";\"Reps\";\"RPE\";\"Distance (meters)\";\"Seconds\";\"Notes\";\"Workout Notes\"",
            "1;\"2026-09-01 18:00:00\";\"Push\";3720;\"Bench Press (Barbell)\";1;60;10;;;0;\"\";\"\"",
            "1;\"2026-09-01 18:00:00\";\"Push\";3720;\"Bench Press (Barbell)\";2;62,5;8;8;;0;\"\";\"\"",
            "1;\"2026-09-01 18:00:00\";\"Push\";3720;\"Plank\";1;0;0;;;60;\"\";\"\"",
            "2;\"2026-09-03 07:30:00\";\"Legs\";1800;\"Running\";1;0;0;;5000;1500;\"\";\"\"",
        ].joined(separator: "\n")
        let p = try CSVTransfer.parseWorkoutCSV(csv, catalogue: catalogue)
        #expect(p.source == "Strong")
        #expect((p.workouts[0].end - p.workouts[0].start) / 60_000 == 62)
        #expect(p.workouts[0].entries[0].sets.map(\.w) == [60, 62.5])
        #expect(p.workouts[0].entries.last?.sets[0].sec == 60)
        #expect(p.workouts[1].entries[0].sets[0].min == 25)
        #expect(p.workouts[1].entries[0].sets[0].speed == 12)
    }
    @Test func gymManeIgnoresVolumeAnd1RMColumns() throws {
        let csv = [
            "date,exercise,muscle,set,reps,weight_kg,volume_kg,est_1rm_kg,distance_km,duration_s,rpe",
            "2026-05-04,Bench Press,Chest,1,8,60,480,75.2,,,8",
            "2026-05-04,Bench Press,Chest,2,7,60,420,73.1,,,9",
            "2026-05-04,Running,Cardio,1,0,0,0,0,3.2,1200,",
        ].joined(separator: "\n")
        let p = try CSVTransfer.parseWorkoutCSV(csv, catalogue: catalogue)
        #expect(p.source == "GymMane")
        #expect(p.skipped == 0)
        let bench = p.workouts[0].entries.first { $0.id == "0025" }
        #expect(bench?.sets.map(\.r) == [8, 7])
        #expect(bench?.sets.map(\.rpe) == [8, 9])
        let run = p.workouts[0].entries.first { $0.sets.first?.min != nil }
        #expect(run?.sets[0].min == 20)
        #expect(run?.sets[0].speed == 9.6)
    }
    @Test func warmupProvenanceAndWorkSetVolume() throws {
        let p = try CSVTransfer.parseWorkoutCSV([
            "Date,Exercise,Weight,Reps,Set Type",
            "2026-08-08,Bench Press,100,5,Warm-up",
            "2026.08.08,Bench Press,80,5,Working",
            "8 Aug 2026,Bench Press,80,5,Working",
            "2026/08/08,Bench Press,85,3,Working",
        ].joined(separator: "\n"), catalogue: catalogue)
        #expect(p.warmups == 1)
        let entry = p.workouts[0].entries[0]
        #expect(entry.sets[0].phase == "warmup")
        #expect(entry.topW == 85)                        // warm-ups stay out of the top weight
        #expect(p.workouts[0].vol == 80 * 5 + 80 * 5 + 85 * 3)
    }
    @Test func hevySupersetAndEscapedNotes() throws {
        let head = "title,start_time,end_time,description,exercise_title,superset_id,exercise_notes,set_index,set_type,weight_kg,reps,distance_km,duration_seconds,rpe"
        let csv = [head,
            "\"Legs\",\"03 Mar 2025, 18:00\",\"03 Mar 2025, 19:00\",\"Felt slow.\\nKnee ok\",\"Squat (Barbell)\",0,\"Belt on\\r\\nLast set hard\",0,normal,100,5,,,",
            "\"Legs\",\"03 Mar 2025, 18:00\",\"03 Mar 2025, 19:00\",\"Felt slow.\\nKnee ok\",\"Chest Fly (Dumbbell)\",0,\"\",0,normal,10,12,,,",
        ].joined(separator: "\n")
        let p = try CSVTransfer.parseWorkoutCSV(csv, catalogue: catalogue)
        #expect(p.source == "Hevy")
        #expect(p.workouts[0].note == "Felt slow.\nKnee ok")
        let squat = p.workouts[0].entries.first { $0.id == "0043" }
        #expect(squat?.note == "Belt on\nLast set hard")
        #expect(squat?.sg != nil)
    }

    // MARK: hostile / malformed rows (import-csv.hostile.test.js)
    @Test func hostileRowsAreSkippedNotThrown() throws {
        let csv = [
            "Date,Exercise,Category,Weight,Weight Unit,Reps",
            "2026-09-10,Squat,Legs,100,kgs,5",
            "2026-09-10,Leg Press,Legs,1e308,kgs,10",
            "2026-09-10,Leg Press,Legs,-50,kgs,-5",
            "2026-09-10,Leg Press,Legs,99999999,kgs,999999",
            "2026-09-10,Leg Press,Legs,200,kgs,1001",
            "0001-01-01,Ancient Lift,Legs,50,kgs,5",
            "9999-12-31,Future Lift,Legs,50,kgs,5",
            "2026-02-31,Bad Date Lift,Legs,50,kgs,5",
            "yesterday,Zorb Twirl,,50,kg,5",
            ",,,",
        ].joined(separator: "\n")
        let p = try CSVTransfer.parseWorkoutCSV(csv, catalogue: catalogue)
        // The all-empty ",,," line is dropped by parseCSV before a row is counted, so nine
        // data rows reach the importer: one valid and eight broken ones.
        #expect(p.skipped == 8)
        #expect(p.workouts.count == 1)
        #expect(p.workouts[0].entries.flatMap(\.sets).count == 1)
    }
    @Test func prototypeNamesStaySafe() throws {
        let head = "Date,Exercise,Category,Weight,Weight Unit,Reps,Distance,Distance Unit,Time,Comment"
        func row(_ cat: String) -> String { "2024-03-07,Zorb Twirl,\(cat),50,kg,5,,,,," }
        for cat in ["__proto__", "constructor"] {
            let p = try CSVTransfer.parseWorkoutCSV([head, row(cat)].joined(separator: "\n"), catalogue: catalogue)
            #expect(p.customExercises.count == 1)
            #expect(!p.customExercises[0].bp.isEmpty && p.customExercises[0].bp != "__proto__")
        }
        // An unknown distance unit must not turn the speed into NaN.
        let p = try CSVTransfer.parseWorkoutCSV([head, "2024-03-07,Zorb Jog,,,,,5,__proto__,30:00,"].joined(separator: "\n"), catalogue: catalogue)
        let s = p.workouts[0].entries[0].sets[0]
        #expect(s.min == 30 && (s.speed ?? 0).isFinite)
    }
    @Test func emptyAndUnrecognisedFilesThrowPreciseErrors() {
        #expect(throws: CSVTransferError.self) { try CSVTransfer.parseWorkoutCSV("") }
        #expect(throws: CSVTransferError.self) { try CSVTransfer.parseWorkoutCSV("Date,Exercise,Weight,Reps\n") }
        #expect(throws: CSVTransferError.self) { try CSVTransfer.parseWorkoutCSV("foo,bar\n1,2") }
        do { _ = try CSVTransfer.parseWorkoutCSV("") } catch { #expect(error as? CSVTransferError == .empty) }
    }
    @Test func junkNeverThrowsAndRecognisedHeaderWithJunkRowsParsesEmpty() throws {
        for nasty in ["\"", "\"\"\"", "\"unterminated", ",,,\n,,,", "\u{0000}\u{0001}", "\u{FEFF}", "Date,Exercise\n" + String(repeating: "\r", count: 1000)] {
            _ = try? CSVTransfer.parseImport(nasty)
        }
        let p = try CSVTransfer.parseWorkoutCSV(
            "Date,Exercise,Category,Weight,Weight Unit,Reps\nx,foo,,50,kg,5\n,,,,,,,,,\na,b,c", catalogue: catalogue)
        #expect(p.workouts.isEmpty && p.from == nil)
    }

    // MARK: measurement CSV columns (measurements-csv.test.js)
    @Test func builtinAndCustomColumnsCarryTheirUnits() {
        #expect(CSVTransfer.builtinCsvColumn(.init("upperArmLeft", "Left upper arm", "Arms")) == "upper_arm_left_cm")
        #expect(CSVTransfer.builtinCsvColumn(.init("bodyFat", "Body fat", "Other", percent: true)) == "body_fat_percent")
        #expect(CSVTransfer.customCsvColumn(name: "Muscle ratio", unit: "%") == "Muscle ratio (%)")
        #expect(CSVTransfer.customCsvColumn(name: "Lean mass", unit: "lb") == "Lean mass (lb)")
        #expect(CSVTransfer.customCsvColumn(name: "Knee", unit: nil) == "Knee (cm)")
        #expect(CSVTransfer.customCsvColumn(name: "Visceral fat", unit: "none") == "Visceral fat")
        #expect(CSVTransfer.parseCustomCsvColumn("Lean mass (lb)") == CSVCustomColumn(name: "Lean mass", unit: "lb"))
        #expect(CSVTransfer.parseCustomCsvColumn("Visceral fat") == CSVCustomColumn(name: "Visceral fat", unit: "none"))
        #expect(CSVTransfer.sameMeasurementKind("kg", "lb") == true)
        #expect(CSVTransfer.sameMeasurementKind("kg", "%") == false)
        #expect(CSVTransfer.fromCsvUnit(2, unit: "in") == 5.08)
    }
    @Test func measurementValidationRejectsValuesNoFieldCanHold() {
        #expect(CSVTransfer.validMeasurement(140, unit: "%") == nil)
        #expect(CSVTransfer.validMeasurement(0, unit: "none") == 0)
        #expect(CSVTransfer.validMeasurement(12, unit: "cm") == 12)
        #expect(CSVTransfer.validMeasurement(-1, unit: "cm") == nil)
        #expect(CSVTransfer.unitKind("kg") == "mass" && CSVTransfer.unitKind("%") == "percent")
    }

    // MARK: body CSV export / import (export-csv.test.js, measurements-csv.test.js)
    @Test func bodyCSVWritesOneRowPerDayWithUnitsInHeader() {
        let readings: [CSVExportReading] = [
            .init(id: "ratio", name: "Muscle ratio", value: 40.5, unit: "%"),
            .init(id: "lean", name: "Lean mass", value: 60, unit: "lb"),
            .init(id: "knee", name: "Knee", value: 38.1, unit: nil),
            .init(id: "visc", name: "Visceral fat", value: 0, unit: "none"),
        ]
        let measure = CSVExportMeasurement(d: "2026-10-01", builtin: ["waist": 84.5, "bodyFat": 17.2], other: readings)
        let defs: [CSVExportCustomMeasurement] = [
            .init(id: "ratio", name: "Muscle ratio", unit: "%"), .init(id: "lean", name: "Lean mass", unit: "lb"),
            .init(id: "knee", name: "Knee", unit: nil), .init(id: "visc", name: "Visceral fat", unit: "none"),
        ]
        let state = CSVExportState(unit: "kg",
            bodyweight: [.init(d: "2026-10-01", w: 80), .init(d: "2026-10-02", w: nil)],
            measurements: [measure], customMeasurements: defs)
        let text = CSVTransfer.bodyCSV(state)
        let rows = CSVTransfer.parseCSV(text)
        #expect(text.hasPrefix("\u{FEFF}") && text.contains("\r\n"))
        #expect(rows[0] == ["date", "weight_kg", "waist_cm", "body_fat_percent", "Muscle ratio (%)", "Lean mass (lb)", "Knee (cm)", "Visceral fat"])
        #expect(rows[1] == ["2026-10-01", "80", "84.5", "17.2", "40.5", "132.3", "38.1", "0"])
        #expect(CSVTransfer.parseCSV(CSVTransfer.bodyCSV(CSVExportState(unit: "lb")))[0][1] == "weight_lb")
    }
    @Test func bodyCSVReadsCustomColumnsBack() throws {
        let csv = "date,weight_kg,waist_cm,Muscle ratio (%),Lean mass (lb),Knee (cm),Visceral fat\n2026-10-01,80,84.5,40.5,132.3,38.1,0\n"
        let parsed = try CSVTransfer.parseBodyweight(csv, unit: "kg")
        #expect(parsed.bodyweight.count == 1)
        #expect(parsed.measurements.count == 1)
        let m = parsed.measurements[0]
        #expect(m.values["waist"] == 84.5)
        #expect(m.other.first { $0.name == "Muscle ratio" }?.unit == "%")
        #expect(m.other.first { $0.name == "Visceral fat" }?.value == 0)
    }
    @Test func anotherAppsExtraColumnsAreNeverMeasurements() throws {
        let p = try CSVTransfer.parseBodyweight("Date,Weight,Notes\n2026-10-01,80,after coffee\n", unit: "kg")
        #expect(p.bodyweight.count == 1)
        #expect(p.measurements.isEmpty)
    }
    @Test func bodyweightDropsImpossibleAndFutureWeights() throws {
        let p = try CSVTransfer.parseBodyweight("Date,Weight (kg)\n2026-01-01,70\n2026-01-02,-70\n2026-01-03,9000\n2099-01-01,70", unit: "kg")
        #expect(p.bodyweight.map(\.day) == ["2026-01-01"])
    }
    @Test func appleHealthRecordsAreConvertedAndJunkDropped() throws {
        let body = "<HealthData>"
            + "<Record type=\"HKQuantityTypeIdentifierBodyMass\" unit=\"kg\" value=\".\" startDate=\"2024-03-07 08:00:00 +0000\"/>"
            + "<Record type=\"HKQuantityTypeIdentifierBodyMass\" unit=\"kg\" value=\"0\" startDate=\"2024-03-08 08:00:00 +0000\"/>"
            + "<Record type=\"HKQuantityTypeIdentifierBodyMass\" unit=\"lb\" value=\"176.4\" startDate=\"2024-03-09 08:00:00 +0000\"/>"
            + "</HealthData>"
        let p = try CSVTransfer.parseAppleHealthBodyweight(body, unit: "kg")
        #expect(p.bodyweight.map(\.w) == [80.01])
        #expect(p.converted == true)
        #expect(throws: CSVTransferError.self) {
            try CSVTransfer.parseAppleHealthBodyweight("<HealthData><Record type=\"HKQuantityTypeIdentifierBodyMass\" value=\".\" startDate=\"2024-03-07 08:00:00 +0000\"/></HealthData>", unit: "kg")
        }
    }

    // MARK: workout CSV export round-trip (export-csv.test.js)
    @Test func workoutsCSVHeaderBOMAndCompletedSetsOnly() {
        let w = CSVExportWorkout(id: "w1", d: "2026-03-02", start: 1_772_451_900_000, end: 1_772_455_800_000,
            name: "Push, day A", note: "Felt \"fresh\"\nslept 8 h",
            entries: [.init(id: "0025", note: "Paused, 1 s", sets: [
                exportSet(w: 40, r: 10, phase: "warmup"), exportSet(w: 62.5, r: 8, rpe: 8.5),
                exportSet(w: 60, r: 8, done: false),
            ])])
        let state = CSVExportState(workouts: [w], catalogue: catalogue)
        let text = CSVTransfer.workoutsCSV(state)
        let rows = CSVTransfer.parseCSV(text)
        let col = { (name: String) -> Int in CSVTransfer.workoutColumns.firstIndex(of: name)! }
        #expect(rows[0] == CSVTransfer.workoutColumns)
        #expect(rows.count == 3)                 // header + 2 completed sets, unticked is out
        #expect(rows[1][col("workout")] == "Push, day A")
        #expect(rows[1][col("workout_note")] == "Felt \"fresh\"\nslept 8 h")
        #expect(rows[1][col("exercise")] == "Barbell Bench Press")   // catalogue name, capWords
        #expect(rows[1][col("exercise_id")] == "0025")
        #expect(rows[1][col("weight")] == "40")
        #expect(rows[1][col("note")] == "Paused, 1 s")               // note on the first row only
        #expect(rows[2][col("note")] == "")
        #expect(rows[2][col("rpe")] == "8.5")
        let counts = CSVTransfer.csvCounts(state)
        #expect(counts.workouts == 1 && counts.sets == 2)
    }
    @Test func emptyHistoryIsJustTheHeader() throws {
        let text = CSVTransfer.workoutsCSV(CSVExportState())
        #expect(CSVTransfer.parseCSV(text) == [CSVTransfer.workoutColumns])
        #expect(throws: CSVTransferError.self) { try CSVTransfer.parseWorkoutCSV(text) }
    }
    @Test func formulaGuardRoundTripsThroughOurOwnHeader() throws {
        let w = CSVExportWorkout(id: "w", d: "2026-03-05", start: 1, end: 1, name: "=HYPERLINK(\"x\")",
            entries: [.init(id: "0025", sets: [exportSet(w: 100, r: 5)])])
        let text = CSVTransfer.workoutsCSV(CSVExportState(workouts: [w], catalogue: catalogue))
        #expect(text.contains("'=HYPERLINK"))       // guarded in the file
        let p = try CSVTransfer.parseWorkoutCSV(text, catalogue: catalogue)
        #expect(p.own == true)
        #expect(p.workouts[0].name == "=HYPERLINK(\"x\")")   // dropped on the way back
    }

    // MARK: deterministic ids / reimport / merge (import-csv.twice / reimport / hostile)
    @Test func importIdIsDeterministicAndPrefixed() {
        #expect(CSVTransfer.importId("im", "Strong|zorb roller") == CSVTransfer.importId("im", "Strong|zorb roller"))
        #expect(CSVTransfer.importId("im", "a") != CSVTransfer.importId("im", "b"))
        #expect(CSVTransfer.importId("iw", "x").hasPrefix("iw"))
    }
    @Test func priorCustomKeepsTheExerciseAlreadyInState() throws {
        let mine = CSVCustomExercise(id: "k3x9old", name: "Bench  Press (barbell)", bp: "chest")
        let p = try CSVTransfer.parseWorkoutCSV(
            "Date,Exercise,Weight,Reps\n2026-09-01,Bench Press (Barbell),80,5", customEx: [mine], catalogue: catalogue)
        #expect(p.customExercises.isEmpty)
        #expect(p.workouts[0].entries[0].id == "k3x9old")
    }
    @Test func mergeAddsAndNeverOverwritesExistingDays() throws {
        let p = try CSVTransfer.parseWorkoutCSV(
            "Date,Exercise,Weight,Reps\n2024-03-07,Zorb Twirl,50,5\n2024-03-08,Zorb Twirl,20,12", catalogue: catalogue)
        let first = CSVTransfer.mergeWorkoutImport(existingDays: ["2024-03-07"], parsed: p)
        #expect(first.result.added == 1 && first.result.skipped == 1)
        let second = CSVTransfer.mergeWorkoutImport(existingDays: ["2024-03-07", "2024-03-08"], parsed: p)
        #expect(second.result.added == 0 && second.result.skipped == 2)
    }
    @Test func bodyweightMergeKeepsExistingDays() throws {
        let p = try CSVTransfer.parseBodyweight("Date,Weight (kg)\n2024-03-07,99\n2024-03-05,79\n2024-03-09,81", unit: "kg")
        let r = CSVTransfer.mergeBodyweightImport(existingDays: ["2024-03-07"], parsed: p)
        #expect(r.result.added == 2 && r.result.skipped == 1)
    }
    @Test func measurementMergeSkipsADayWhoseOnlyValueNoFieldCanHold() throws {
        let p = try CSVTransfer.parseBodyweight("date,weight_kg,Muscle ratio (%)\n2026-10-05,,140\n", unit: "kg")
        let kept = CSVTransfer.mergeMeasurements(parsed: p.measurements, existingDays: [],
                                                 customFields: [("Muscle ratio", "%")])
        #expect(kept.isEmpty)                      // 140 % cannot be stored, so no day comes in
    }
}
