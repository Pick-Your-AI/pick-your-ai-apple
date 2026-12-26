import Foundation
import PlannerCore

/// One way a worked scenario disagrees with a canonical cost-estimate record.
public enum ScenarioReconciliationDifference: Equatable, Sendable {
    case buildIDDiffers
    case buildRevisionDiffers
    case pricebookIDDiffers
    case periodDaysDiffers
    case currencyDiffers
    case duplicateRecordLineID(String)
    /// A line the scenario priced is absent from the record.
    case recordLineMissing(String)
    /// The record prices a line the scenario does not have.
    case unexpectedRecordLine(String)
    /// The record prices a line the scenario left uncovered.
    case uncoveredLinePricedByRecord(String)
    case selectionDiffers(String)
    case priceRateDiffers(String)
    case meterDiffers(String)
    case quantityDiffers(String)
    case unitPriceDiffers(String)
    case amountDiffers(String)
    case lineCurrencyDiffers(String)
    case assumptionMissing(lineID: String, assumption: String)
    case unreadableRecordDecimal(String)
    case recordLinesDoNotSumToSubtotal
    case recordSubtotalPlusTaxDiffersFromTotal
    case subtotalDiffers
    case coverageDiffers
    case unpricedSelectionsDiffer
}

/// Compares a client-side worked scenario (Apple #77) with a structurally valid
/// frozen-v1 cost-estimate record from the canonical service. Record lines are
/// matched to scenario lines by identifier. Decimal values compare numerically;
/// spelling differences such as `576` and `576.00` are not differences. Nothing
/// is repaired, converted or recalculated on the record's behalf.
public enum ScenarioCostReconciliation {
    public static func reconcile(_ estimate: ScenarioCostEstimate,
                                 against record: CostEstimateRecord) -> [ScenarioReconciliationDifference] {
        var differences: [ScenarioReconciliationDifference] = []
        let scenario = estimate.scenario
        func same(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
        func number(_ text: String, _ owner: String) -> ContractDecimal? {
            guard let value = try? ContractDecimal(text) else {
                differences.append(.unreadableRecordDecimal(owner))
                return nil
            }
            return value
        }

        if !same(record.buildID, scenario.buildID) { differences.append(.buildIDDiffers) }
        if record.buildRevision != Decimal(scenario.buildRevision) { differences.append(.buildRevisionDiffers) }
        if !same(record.pricebookID, scenario.pricebookID) { differences.append(.pricebookIDDiffers) }
        if record.periodDays != Decimal(scenario.periodDays) { differences.append(.periodDaysDiffers) }
        if !same(record.currency, scenario.currency) { differences.append(.currencyDiffers) }

        var recordLines: [String: CostEstimateLineItem] = [:]
        for line in record.lineItems {
            if recordLines[line.id] != nil {
                differences.append(.duplicateRecordLineID(line.id))
            } else {
                recordLines[line.id] = line
            }
        }

        let uncoveredIDs = Set(estimate.uncoveredLines.map(\.usageLineID))
        let pricedIDs = Set(estimate.pricedLines.map(\.usageLineID))
        for line in estimate.pricedLines {
            guard let recorded = recordLines[line.usageLineID] else {
                differences.append(.recordLineMissing(line.usageLineID))
                continue
            }
            let id = line.usageLineID
            if !same(recorded.selectionID, line.selectionID) { differences.append(.selectionDiffers(id)) }
            if !same(recorded.priceRateID, line.priceRateID) { differences.append(.priceRateDiffers(id)) }
            if recorded.meter.rawValue != line.meter.rawValue { differences.append(.meterDiffers(id)) }
            if let quantity = number(recorded.quantity, id), quantity != line.quantity {
                differences.append(.quantityDiffers(id))
            }
            if let price = number(recorded.unitPrice.amount, id), price != line.unitPrice.amount {
                differences.append(.unitPriceDiffers(id))
            }
            if let amount = number(recorded.amount.amount, id), amount != line.amount.amount {
                differences.append(.amountDiffers(id))
            }
            if !same(recorded.unitPrice.currency, scenario.currency) || !same(recorded.amount.currency, scenario.currency) {
                differences.append(.lineCurrencyDiffers(id))
            }
            let recordedAssumptions = recorded.assumptions
            for assumption in line.assumptions where !recordedAssumptions.contains(where: { same($0, assumption) }) {
                differences.append(.assumptionMissing(lineID: id, assumption: assumption))
            }
        }
        var reported = Set<String>()
        for line in record.lineItems where !pricedIDs.contains(line.id) && reported.insert(line.id).inserted {
            differences.append(uncoveredIDs.contains(line.id) ? .uncoveredLinePricedByRecord(line.id)
                                                              : .unexpectedRecordLine(line.id))
        }

        // The record's own arithmetic, which its frozen schema does not enforce.
        var lineSum: ContractDecimal? = try? ContractDecimal("0")
        for line in record.lineItems {
            if let sum = lineSum, let amount = number(line.amount.amount, line.id) {
                lineSum = sum + amount
            } else {
                lineSum = nil
            }
        }
        let subtotal = number(record.subtotal.amount, "subtotal")
        let tax = number(record.tax.amount, "tax")
        let total = number(record.total.amount, "total")
        if let lineSum, let subtotal, lineSum != subtotal { differences.append(.recordLinesDoNotSumToSubtotal) }
        if let subtotal, let tax, let total, subtotal + tax != total {
            differences.append(.recordSubtotalPlusTaxDiffersFromTotal)
        }
        if let subtotal {
            let covered = estimate.coveredSubtotal?.amount ?? (try? ContractDecimal("0"))
            if covered != subtotal { differences.append(.subtotalDiffers) }
        }
        if record.coverage.rawValue != estimate.coverage.rawValue { differences.append(.coverageDiffers) }
        if Set(record.unpricedSelectionIDs) != Set(estimate.unpricedSelectionIDs) {
            differences.append(.unpricedSelectionsDiffer)
        }
        return differences
    }
}
