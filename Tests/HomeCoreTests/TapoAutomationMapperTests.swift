import Foundation
import Testing
@testable import HomeCore

struct TapoAutomationMapperTests {
    private func json(_ string: String) throws -> JSONValue {
        try JSONValue.decode(string: string)
    }

    @Test func parsesPopulatedSmartScheduleRuleList() throws {
        let response = try json(#"""
        {
          "enable": true,
          "rule_list": [{
            "day": 20,
            "desired_states": {"on": true},
            "e_action": "none",
            "e_min": 0,
            "e_type": "normal",
            "enable": true,
            "id": "S1",
            "mode": "repeat",
            "month": 1,
            "s_min": 710,
            "s_type": "normal",
            "time_offset": 0,
            "week_day": 127,
            "year": 2024
          }],
          "schedule_rule_max_count": 32,
          "start_index": 0,
          "sum": 1
        }
        """#)

        let list = try #require(TapoAutomationMapper.scheduleList(from: response))
        #expect(list.isEnabled == true)
        #expect(list.maximumRules == 32)
        #expect(list.rules.count == 1)
        let rule = list.rules[0]
        #expect(rule.id == "S1")
        #expect(rule.isEnabled)
        #expect(rule.time == .clock(hour: 11, minute: 50))
        #expect(rule.repeatDays == .everyDay)
        #expect(rule.desiredStates == ["on": .bool(true)])
        #expect(rule.additionalFields.isEmpty)
    }

    @Test func scheduleWireShapeMatchesReverseEngineeredSmartProtocol() throws {
        let rule = DeviceScheduleRule(
            isEnabled: true,
            time: .clock(hour: 23, minute: 30),
            repeatDays: .monday.union(.wednesday),
            desiredStates: ["on": .bool(false)],
            additionalFields: ["future_firmware_field": .string("preserved")]
        )

        let wire = TapoAutomationMapper.wireScheduleRule(rule, includeID: false)
        #expect(wire["id"] == nil)
        #expect(wire["enable"] == .bool(true))
        #expect(wire["year"] == .number(1970))
        #expect(wire["month"] == .number(1))
        #expect(wire["day"] == .number(1))
        #expect(wire["s_type"] == .string("normal"))
        #expect(wire["s_min"] == .number(1410))
        #expect(wire["time_offset"] == .number(0))
        #expect(wire["week_day"] == .number(10))
        #expect(wire["mode"] == .string("repeat"))
        #expect(wire["e_min"] == .number(0))
        #expect(wire["e_type"] == .string("normal"))
        #expect(wire["e_action"] == .string("none"))
        #expect(wire["desired_states"] == .object(["on": .bool(false)]))
        #expect(wire["future_firmware_field"] == .string("preserved"))
        #expect(wire["s_action"] == nil)
    }

    @Test func sunriseAndSunsetRulesRoundTripThroughWireShape() throws {
        let sunrise = DeviceScheduleRule(
            id: "S7",
            isEnabled: false,
            time: .sunrise(offsetMinutes: -30),
            repeatDays: .weekdays,
            desiredStates: ["on": .bool(true)]
        )
        let sunriseWire = TapoAutomationMapper.wireScheduleRule(sunrise, includeID: true)
        #expect(sunriseWire["s_type"] == .string("sunrise"))
        #expect(sunriseWire["time_offset"] == .number(-30))
        #expect(sunriseWire["s_min"] == .number(0))
        #expect(sunriseWire["week_day"] == .number(62))
        let parsedSunrise = try #require(TapoAutomationMapper.scheduleRule(from: sunriseWire))
        #expect(parsedSunrise.time == .sunrise(offsetMinutes: -30))
        #expect(parsedSunrise.repeatDays == .weekdays)
        #expect(parsedSunrise.isEnabled == false)

        let sunset = DeviceScheduleRule(
            time: .sunset(offsetMinutes: 60),
            desiredStates: ["on": .bool(true)]
        )
        let sunsetWire = TapoAutomationMapper.wireScheduleRule(sunset, includeID: false)
        #expect(sunsetWire["s_type"] == .string("sunset"))
        #expect(sunsetWire["mode"] == .string("once"))
        #expect(sunsetWire["time_offset"] == .number(60))
    }

    @Test func legacyScheduleActionFallbackParsesWithoutDiscardingUnknownFields() throws {
        let raw = try json(#"""
        {
          "id":"S9", "enable":1, "mode":"once", "s_type":"normal", "s_min":90,
          "s_action":"off", "future_nested":{"x":2}
        }
        """#)
        let rule = try #require(TapoAutomationMapper.scheduleRule(from: raw))
        #expect(rule.time == .clock(hour: 1, minute: 30))
        #expect(rule.desiredStates == ["on": .bool(false)])
        #expect(rule.additionalFields["future_nested"] == .object(["x": .number(2)]))
    }

    @Test func unknownScheduleTimeTypeIsHonestButNotEditable() throws {
        let raw = try json(#"""
        {"id":"S2","enable":true,"mode":"once","s_type":"moonrise","s_min":100,"time_offset":5,"desired_states":{"on":true}}
        """#)
        let rule = try #require(TapoAutomationMapper.scheduleRule(from: raw))
        guard case .unsupported(let kind, let minuteOfDay, let offset) = rule.time else {
            Issue.record("Expected unsupported schedule time")
            return
        }
        #expect(kind == "moonrise")
        #expect(minuteOfDay == 100)
        #expect(offset == 5)
        #expect(throws: CommandValidationError.self) {
            try rule.validate()
        }
    }

    @Test func countdownRulesParseAndWriteTapoSmartShape() throws {
        let response = try json(#"""
        {
          "countdown_rule_max_count": 1,
          "enable": true,
          "rule_list": [{
            "id":"C1", "enable":true, "delay":300, "remain":120,
            "desired_states":{"on":false}, "future_field":"kept"
          }]
        }
        """#)
        let list = try #require(TapoAutomationMapper.countdownList(from: response))
        #expect(list.maximumRules == 1)
        #expect(list.rules.count == 1)
        let rule = list.rules[0]
        #expect(rule.id == "C1")
        #expect(rule.delaySeconds == 300)
        #expect(rule.remainingSeconds == 120)
        #expect(rule.desiredStates == ["on": .bool(false)])
        #expect(rule.additionalFields["future_field"] == .string("kept"))

        let wire = TapoAutomationMapper.wireCountdownRule(
            id: "C1",
            isEnabled: true,
            delaySeconds: 90,
            desiredStates: ["on": .bool(true)],
            additionalFields: rule.additionalFields
        )
        #expect(wire["id"] == .string("C1"))
        #expect(wire["enable"] == .bool(true))
        #expect(wire["delay"] == .number(90))
        #expect(wire["desired_states"] == .object(["on": .bool(true)]))
        #expect(wire["future_field"] == .string("kept"))
        #expect(wire["action"] == nil)
    }

    @Test func legacyCountdownActionFallbackParses() throws {
        let raw = try json(#"{"id":"C2","enable":1,"delay":60,"remain":30,"action":"on"}"#)
        let rule = try #require(TapoAutomationMapper.countdownRule(from: raw))
        #expect(rule.desiredStates == ["on": .bool(true)])
    }

    @Test func awayModeRuleParsesObservedSmartShape() throws {
        let response = try json(#"""
        {
          "antitheft_rule_max_count": 1,
          "enable": false,
          "rule_list": [{
            "day": 0,
            "enable": false,
            "end_min": 1320,
            "end_time_offset": 0,
            "end_time_type": "normal",
            "frequency": 5,
            "id": "A1",
            "mode": "repeat",
            "month": 0,
            "start_min": 990,
            "start_time_offset": 0,
            "start_time_type": "normal",
            "week_day": 127,
            "year": 0
          }]
        }
        """#)
        let list = try #require(TapoAutomationMapper.awayModeList(from: response))
        #expect(list.maximumRules == 1)
        #expect(list.isEnabled == false)
        let rule = try #require(list.rules.first)
        #expect(rule.id == "A1")
        #expect(rule.startTime == .clock(hour: 16, minute: 30))
        #expect(rule.endTime == .clock(hour: 22, minute: 0))
        #expect(rule.repeatDays == .everyDay)
        #expect(rule.frequency == 5)
    }

    @Test func awayModeWireShapeUsesSolarTimesAndDefaultFrequency() throws {
        let rule = DeviceAwayModeRule(
            id: "A1",
            isEnabled: true,
            startTime: .sunset(offsetMinutes: -15),
            endTime: .sunrise(offsetMinutes: 30),
            repeatDays: .weekend,
            frequency: nil
        )
        let wire = TapoAutomationMapper.wireAwayModeRule(rule, includeID: true)
        #expect(wire["id"] == .string("A1"))
        #expect(wire["enable"] == .bool(true))
        #expect(wire["start_time_type"] == .string("sunset"))
        #expect(wire["start_time_offset"] == .number(-15))
        #expect(wire["start_min"] == .number(0))
        #expect(wire["end_time_type"] == .string("sunrise"))
        #expect(wire["end_time_offset"] == .number(30))
        #expect(wire["end_min"] == .number(0))
        #expect(wire["mode"] == .string("repeat"))
        #expect(wire["week_day"] == .number(65))
        #expect(wire["frequency"] == .number(5))
        #expect(wire["year"] == .number(0))
        #expect(wire["month"] == .number(0))
        #expect(wire["day"] == .number(0))
    }

    @Test func removalAndOverallEnableShapesAreExplicit() throws {
        let specific = TapoAutomationMapper.removeScheduleRulesParameters(ids: ["S1", "S2"])
        #expect(specific["remove_all"] == .bool(false))
        #expect(specific["rule_list"] == .array([
            .object(["id": .string("S1")]),
            .object(["id": .string("S2")])
        ]))
        #expect(TapoAutomationMapper.removeScheduleRulesParameters(ids: nil)["rule_list"] == nil)
        #expect(TapoAutomationMapper.removeScheduleRulesParameters(ids: nil)["remove_all"] == .bool(true))
        #expect(TapoAutomationMapper.removeCountdownRulesParameters(ids: nil)["remove_all"] == .bool(true))
        #expect(TapoAutomationMapper.removeAwayModeRulesParameters(ids: nil)["remove_all"] == .bool(true))
        #expect(TapoAutomationMapper.setScheduleEnabledParameters(true) == .object(["enable": .bool(true)]))
        #expect(TapoAutomationMapper.setAwayModeEnabledParameters(false) == .object(["enable": .bool(false)]))
    }
}
