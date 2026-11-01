import Foundation
import Testing
@testable import OpenGymCore
struct ExternalImportPreviewTests {
    @Test func csvReadsQuotedNamesAndMultilineNotes()throws {
        let input="exercise_title,notes,weight_kg\r\n\"Press, Bench\",\"Line 1\nLine \"\"2\"\"\",60\r\n"
        let p=try ExternalCSVPreview.parse(Data(input.utf8))
        #expect(p.rows.count==1);#expect(p.exerciseNames==["Press, Bench"]);#expect(p.rows[0][1]=="Line 1\nLine \"2\"")
    }
    @Test func malformedCsvNeverAppearsReadyToImport() {
        for input in ["a,b\n1", "a,a\n1,2", "a,b\n\"unfinished", "a,b\n\"done\"x,2"] {
            #expect(throws:GymError.self){try ExternalCSVPreview.parse(Data(input.utf8))}
        }
    }
}

extension ExternalImportPreviewTests {
    @Test func csvExportNeutralizesFormulaText() {
        for input in ["=1+1","+cmd","-formula","@SUM(1)","\t=1", " \n=1"] {
            #expect(CSVExport.textCell(input).hasPrefix("\"'"))
        }
        #expect(CSVExport.textCell("Bench \"A\"")=="\"Bench \"\"A\"\"\"")
        #expect(CSVExport.textCell("60")=="\"60\"")
    }
}

extension ExternalImportPreviewTests {
    @Test func mappingPreviewNeverClaimsRowsAreSessions()throws {
        let p=try ExternalCSVPreview.parse(Data("exercise_title,start_time,weight_kg,reps\nBench,2026-01-01,50,5\nBench,2026-01-01,50,5\nRun,unknown,NaN,-1".utf8))
        #expect(p.duplicateRowCount==1);#expect(p.numericIssueCount==1)
        #expect(p.fieldMapping.first{$0.field=="公斤重量"}?.column=="weight_kg")
        #expect(p.fieldMapping.first{$0.field=="动作 ID"}?.column==nil)
    }
    @Test func replacementSummaryIncludesDeletionAndInvalidDate()throws {
        func workout(_ id:String,_ date:String)->JSONValue {.object(["id":.string(id),"d":.string(date),"entries":.array([])])}
        let old=try OpenGymBackup(raw:["workouts":.array([workout("same","2026-01-01"),workout("lost","2026-02-01")])])
        let next=try OpenGymBackup(raw:["workouts":.array([workout("same","2026-01-01"),workout("new","2026-02-30")])])
        let s=BackupImportSummary(incoming:next,current:old)
        #expect(s.matchingIDs==1);#expect(s.removedIDs==1);#expect(s.matchingDates==1);#expect(s.invalidDates==1)
        #expect(s.dateRange=="2026-01-01 — 2026-01-01")
    }
}

extension ExternalImportPreviewTests {
    @Test func previewRejectsOversizeAndNonUTF8() {
        #expect(throws:GymError.self){try ExternalCSVPreview.parse(Data(repeating:65,count:10*1024*1024+1))}
        #expect(throws:GymError.self){try ExternalCSVPreview.parse(Data([0xff,0xfe]))}
    }
    @Test func summaryOfEmptyBackupDoesNotInventRange() {
        let summary=BackupImportSummary(incoming:OpenGymBackup(),current:nil)
        #expect(summary.workouts==0);#expect(summary.removedIDs==0);#expect(summary.invalidDates==0)
        #expect(summary.dateRange=="无有效 YYYY-MM-DD 日期")
    }
}
