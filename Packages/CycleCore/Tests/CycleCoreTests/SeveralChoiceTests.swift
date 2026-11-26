// Choosing several options and the stand-alone choices (step 25e; Req 3.5, 3.9;
// design.md, the daily entry options table).
@testable import CycleCore
import Foundation
import XCTest

final class SeveralChoiceTests: XCTestCase {
    /// Exactly "No symptoms", "All normal", "Rest day" and discharge's "None"
    /// stand alone.
    func testTheStandAloneChoices() {
        XCTAssertEqual(Symptom.allCases.filter(\.standsAlone), [.noSymptoms])
        XCTAssertEqual(Digestion.allCases.filter(\.standsAlone), [.allNormal])
        XCTAssertEqual(PhysicalActivity.allCases.filter(\.standsAlone), [.restDay])
        XCTAssertEqual(Discharge.allCases.filter(\.standsAlone), [.noDischarge])
        XCTAssertEqual(Mood.allCases.filter(\.standsAlone), [])
        XCTAssertEqual(SexualActivityChoice.allCases.filter(\.standsAlone), [])
    }

    /// The options, in Diya's order (25 November).
    func testTheOptionsInOrder() {
        XCTAssertEqual(Symptom.allCases, [.cramps, .headache, .backache, .tenderChest, .acne, .fatigue, .cravings,
                                          .hotFlushes, .brainFog, .noSymptoms])
        XCTAssertEqual(Digestion.allCases, [.nausea, .bloating, .gas, .constipation, .diarrhoea, .heartburn,
                                            .stomachAche, .lossOfAppetite, .allNormal])
        XCTAssertEqual(PhysicalActivity.allCases, [.walking, .running, .cycling, .swimming, .yogaOrStretching,
                                                   .strengthTraining, .dancing, .teamSports, .restDay])
        XCTAssertEqual(Discharge.allCases, [.noDischarge, .sticky, .creamy, .watery, .stretchy, .clumpy,
                                            .unusualColour, .unusualSmell, .other])
        XCTAssertEqual(SexualActivityChoice.allCases, [.solo, .partnered, .oral, .anal, .touch, .toys, .orgasm,
                                                       .noOrgasm])
        XCTAssertEqual(PregnancyTestResult.allCases, [.positive, .negative, .unclear])
        // The stored names of the options that existed before step 25e are unchanged.
        XCTAssertEqual(Discharge.noDischarge.rawValue, "none")
        XCTAssertEqual(Mood.allCases.map(\.rawValue).filter { ["calm", "happy", "low", "irritable", "anxious",
                                                               "sensitive"].contains($0) }.count, 6)
    }

    func testPickingAddsOrRemovesOneChoice() {
        var symptoms: Set<Symptom> = []
        symptoms = symptoms.toggling(.cramps)
        XCTAssertEqual(symptoms, [.cramps])
        symptoms = symptoms.toggling(.headache)
        XCTAssertEqual(symptoms, [.cramps, .headache])
        symptoms = symptoms.toggling(.cramps)
        XCTAssertEqual(symptoms, [.headache])
        symptoms = symptoms.toggling(.headache)
        XCTAssertEqual(symptoms, [])
    }

    /// Picking a stand-alone choice clears the others; picking any other choice
    /// clears it; tapping it again clears it.
    func testAStandAloneChoiceClearsTheOthersAndIsClearedByThem() {
        XCTAssertEqual(Set<Symptom>([.cramps, .acne]).toggling(.noSymptoms), [.noSymptoms])
        XCTAssertEqual(Set<Symptom>([.noSymptoms]).toggling(.acne), [.acne])
        XCTAssertEqual(Set<Symptom>([.noSymptoms]).toggling(.noSymptoms), [])

        XCTAssertEqual(Set<Digestion>([.gas, .nausea]).toggling(.allNormal), [.allNormal])
        XCTAssertEqual(Set<Digestion>([.allNormal]).toggling(.bloating), [.bloating])

        XCTAssertEqual(Set<PhysicalActivity>([.walking, .yogaOrStretching]).toggling(.restDay), [.restDay])
        XCTAssertEqual(Set<PhysicalActivity>([.restDay]).toggling(.running), [.running])

        XCTAssertEqual(Set<Discharge>([.creamy, .stretchy]).toggling(.noDischarge), [.noDischarge])
        XCTAssertEqual(Set<Discharge>([.noDischarge]).toggling(.watery), [.watery])

        // No stand-alone choice in mood or the sexual activity choices: they stack.
        XCTAssertEqual(Set<Mood>([.calm, .stressed]).toggling(.moodSwings), [.calm, .stressed, .moodSwings])
        XCTAssertEqual(Set<SexualActivityChoice>([.orgasm]).toggling(.noOrgasm), [.orgasm, .noOrgasm])
    }

    func testOrderedFollowsTheOptionOrder() {
        XCTAssertEqual(Set<Discharge>([.other, .noDischarge, .unusualColour]).ordered, [.noDischarge, .unusualColour, .other])
        XCTAssertEqual(Set<Mood>([.unmotivated, .calm, .confident]).ordered, [.calm, .confident, .unmotivated])
    }

    /// Choices belong to a yes: adding one to a No makes it a yes, and a No has
    /// none (Req 3.5).
    func testSexualActivityChoicesBelongToAYes() throws {
        var activity = SexualActivity.no
        activity.choices = [.solo]
        XCTAssertTrue(activity.happened)
        XCTAssertEqual(activity, SexualActivity(choices: [.solo]))
        XCTAssertEqual(SexualActivity.no.choices, [])

        // Codable: `choices` only when there are some, so a yes without any keeps
        // its old form; a No with choices is refused.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(String(decoding: try encoder.encode(SexualActivity(tags: ["a"])), as: UTF8.self), #"{"tags":["a"]}"#)
        XCTAssertEqual(String(decoding: try encoder.encode(SexualActivity(choices: [.toys, .solo])), as: UTF8.self),
                       #"{"choices":["solo","toys"],"tags":[]}"#)
        let decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(SexualActivity.self, from: Data(#"{"tags":[]}"#.utf8)), SexualActivity())
        XCTAssertEqual(try decoder.decode(SexualActivity.self, from: Data(#"{"choices":["oral"],"tags":["x"]}"#.utf8)),
                       SexualActivity(choices: [.oral], tags: ["x"]))
        XCTAssertThrowsError(try decoder.decode(SexualActivity.self,
                                                from: Data(#"{"happened":false,"choices":["oral"],"tags":[]}"#.utf8)))
    }
}
