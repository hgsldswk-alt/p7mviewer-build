import SwiftUI

enum Palette {
    static func rgb(_ hex: Int) -> Color {
        Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static let wine = rgb(0x440800)
    static let blue = rgb(0x6885B5)
    static let vanilla = rgb(0xF9F0BE)
    static let orange = rgb(0xB04111)
    static let teal = rgb(0x2A8C82)
    static let gold = rgb(0xE3B23C)
    static let paper = rgb(0xF7F5F0)
    static let ink = rgb(0x2E211E)
}

struct Card<Content: View>: View {
    var color: Color = .white
    let content: Content
    init(_ color: Color = .white, @ViewBuilder content: () -> Content) {
        self.color = color
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(color, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Palette.wine.opacity(0.055), radius: 7, y: 3)
    }
}

struct PrimaryButton: View {
    let title: String
    let symbol: String
    var dark = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.headline)
                .foregroundStyle(dark ? Palette.wine : Color.white)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(dark ? Palette.vanilla : Palette.orange, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain).opacity(enabled ? 1 : 0.55)
    }
}

struct LedgerPage<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(16).padding(.bottom, 24).frame(maxWidth: .infinity)
        }
        .background(Palette.paper.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct Field: View {
    let label: String
    let value: String
    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value.isEmpty ? "—" : value
    }

    var body: some View {
        LabeledContent {
            Text(value).multilineTextAlignment(.trailing).monospacedDigit()
                .foregroundStyle(Palette.ink).textSelection(.enabled)
        } label: { Text(label).foregroundStyle(.secondary) }
        .font(.subheadline)
    }
}

struct Badge: View {
    let title: String
    var color = Palette.blue
    var body: some View {
        Text(title).font(.caption.weight(.semibold))
            .foregroundStyle(Palette.ink).padding(.horizontal, 9).padding(.vertical, 5)
            .background(color.opacity(0.22), in: Capsule())
    }
}

struct ActionLabel: View {
    let title: String
    let symbol: String
    var locked = false
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Palette.orange).frame(width: 24)
            Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
            Spacer()
            Image(systemName: locked ? "lock.fill" : "chevron.right")
                .font(.caption.bold()).foregroundStyle(.secondary)
        }
        .foregroundStyle(Palette.ink).frame(minHeight: 44).contentShape(Rectangle())
    }
}

func money(_ value: Decimal?, _ currency: String, _ locale: Locale) -> String {
    guard let value else { return "—" }
    if currency.isEmpty { return value.formatted(.number.locale(locale).precision(.fractionLength(2...4))) }
    return value.formatted(.currency(code: currency).locale(locale))
}

func dateText(_ raw: String, _ locale: Locale) -> String {
    guard let day = invoiceDate(raw) else { return raw }
    return day.formatted(.dateTime.day().month(.abbreviated).year().locale(locale))
}

func invoiceDate(_ raw: String) -> Date? {
    guard raw.count == 10 else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.date(from: raw)
}

func yearMonth(_ date: Date = Date()) -> String {
    let cal = Calendar(identifier: .gregorian)
    return String(format: "%04d-%02d", cal.component(.year, from: date), cal.component(.month, from: date))
}

extension OpenedFile {
    var dueBadge: Badge? {
        if paid { return Badge(title: tr("Paid"), color: Palette.teal) }
        guard let invoice, let date = invoiceDate(invoice.dueDate) else { return nil }
        let cal = Calendar(identifier: .gregorian)
        let today = cal.startOfDay(for: Date())
        if date < today { return Badge(title: tr("Overdue"), color: Palette.orange) }
        if let soon = cal.date(byAdding: .day, value: 3, to: today), date <= soon {
            return Badge(title: tr("Due soon"), color: Palette.gold)
        }
        return nil
    }
}

struct RateList: View {
    let rows: [InvoiceSummary.RateRow]
    let currency: String
    @EnvironmentObject private var model: ViewerModel
    var body: some View {
        if !rows.isEmpty {
            Card {
                Text(tr("By VAT rate")).font(.headline)
                Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text(tr("Rate")).gridColumnAlignment(.leading)
                        Text(tr("Taxable")).frame(maxWidth: .infinity, alignment: .trailing)
                        Text(tr("VAT"))
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(rows, id: \.rate) { row in
                        GridRow {
                            Text(row.rate.formatted(.number.locale(model.locale)) + "%").bold()
                            Text(money(row.taxable, currency, model.locale))
                            Text(money(row.vat, currency, model.locale))
                        }
                    }
                }
                .font(.subheadline).monospacedDigit().multilineTextAlignment(.trailing)
            }
        }
    }
}

struct EmptyState: View {
    let title: String
    var body: some View {
        VStack(spacing: 15) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 54, weight: .light)).foregroundStyle(Palette.orange, Palette.wine)
                .padding(22).background(Palette.vanilla, in: Circle()).accessibilityHidden(true)
            Text(title).font(.title3.bold())
            Text(tr("Choose a file or share an attachment from Mail or PEC with P7M Viewer."))
                .font(.subheadline).foregroundStyle(.secondary)
            Text(tr("Invoices stay on this device.")).font(.footnote.weight(.medium))
        }
        .multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
    }
}
