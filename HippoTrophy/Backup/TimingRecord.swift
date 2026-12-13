import Foundation

extension TimingRecord {
    /// Nil for a clock still running: the file says what was trained.
    nonisolated init?(_ timing: SetTiming) {
        guard let seconds = timing.seconds else { return nil }
        self.init(
            startedAt: timing.startedAt,
            pauses: timing.pauses.map { Pause(from: $0.start, to: $0.end) },
            seconds: seconds,
            heartRate: timing.heartRate
        )
    }

    nonisolated var timing: SetTiming {
        SetTiming(
            startedAt: startedAt,
            pauses: pauses.filter { $0.from <= $0.to }.map { DateInterval(start: $0.from, end: $0.to) },
            seconds: seconds,
            heartRate: heartRate
        )
    }
}

extension SetRecord {
    /// The set as its clock sees it: `SetEntry.clocked`, on a record.
    var clocked: TimedSet {
        get {
            func number(_ type: FieldType) -> Int? { values.first { $0.type == type.rawValue }?.number.map { Int($0) } }
            return TimedSet(
                timing: timing?.timing, isDone: done, doneAt: doneAt,
                seconds: number(.time), heartRate: number(.heartRate),
                logsHeartRate: values.contains { $0.type == FieldType.heartRate.rawValue }
            )
        }
        set {
            func write(_ number: Int?, to type: FieldType) {
                guard let index = values.firstIndex(where: { $0.type == type.rawValue }), values[index].number.map({ Int($0) }) != number else { return }
                values[index].number = number.map(Double.init)
            }
            timing = newValue.timing.flatMap(TimingRecord.init)
            done = newValue.isDone
            doneAt = newValue.doneAt
            write(newValue.seconds, to: .time)
            write(newValue.heartRate, to: .heartRate)
        }
    }
}
