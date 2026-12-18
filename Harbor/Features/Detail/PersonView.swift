import SwiftUI

/// A cast or crew member: photo, bio and the titles they are known for.
struct PersonView: View {
    let route: PersonRoute
    @State private var person: TMDBPerson?
    @State private var loading = true
    @State private var expanded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if let bio = person?.biography, !bio.isEmpty { biography(bio) }
                if let person, !person.knownFor.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: Studio.on ? "Known for" : "Known For")
                        StaticMetaGrid(metas: person.knownFor)
                    }
                } else if loading {
                    MetaGridSkeleton()
                } else if person == nil {
                    EmptyStateView(symbol: "person.crop.circle.badge.exclamationmark", title: "Couldn't load this person",
                                   message: "Check your connection and TMDB key, then try again.",
                                   actionTitle: "Try again") { Task { await load() } }
                        .frame(minHeight: 280)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .harborBackground()
        .modifier(DetailPageTitle(title: route.name, after: 110))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let imdb = person?.imdbId, let url = URL(string: "https://www.imdb.com/name/\(imdb)/") {
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share")
                }
            }
        }
        .task { if person == nil { await load() } }
    }

    private func load() async {
        loading = true
        let result = await TMDB.person(id: route.id)
        guard !Task.isCancelled else { return }
        withAnimation(.harbor()) { person = result }
        loading = false
    }

    @ViewBuilder private var header: some View {
        if Studio.on { studioHeader } else { classicHeader }
    }

    private var studioHeader: some View {
        HStack(alignment: .center, spacing: 18) {
            RemoteImage(url: person?.photo ?? route.photo, maxPoints: 200) {
                ZStack {
                    Color.elevated
                    Image(systemName: "person.fill").font(.system(size: 34)).foregroundStyle(Color.inkSubtle)
                }
            }
            .frame(width: 112, height: 112)
            .clipShape(Circle())
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(person?.name ?? route.name)
                    .font(.studio(Studio.titleSize, .semibold)).foregroundStyle(Color.ink)
                    .lineLimit(3).minimumScaleFactor(0.8).padding(.bottom, 2)
                    .accessibilityAddTraits(.isHeader)
                Group {
                    if let dept = person?.department, !dept.isEmpty { Text(dept).foregroundStyle(Color.inkMuted) }
                    if let life = lifeLine { Text(life.replacingOccurrences(of: " · ", with: ", ").replacingOccurrences(of: " – ", with: " to ")) }
                    if let place = person?.placeOfBirth { Text(place).lineLimit(2) }
                }
                .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Spacing.page)
    }

    private var classicHeader: some View {
        HStack(alignment: .center, spacing: 16) {
            RemoteImage(url: person?.photo ?? route.photo, maxPoints: 200) {
                ZStack {
                    Color.elevated
                    Image(systemName: "person.fill").font(.system(size: 38)).foregroundStyle(Color.inkSubtle)
                }
            }
            .frame(width: 112, height: 150)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text(person?.name ?? route.name)
                    .font(.display(26, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(3).minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                if let dept = person?.department, !dept.isEmpty {
                    Text(dept).font(.system(size: 14.5, weight: .medium)).foregroundStyle(Color.inkMuted)
                }
                if let life = lifeLine {
                    Text(life).font(.system(size: 13.5)).foregroundStyle(Color.inkSubtle)
                }
                if let place = person?.placeOfBirth {
                    Text(place).font(.system(size: 13.5)).foregroundStyle(Color.inkSubtle).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Spacing.page)
    }

    /// "Born 12 May 1970 · age 56", or the life span when the person has died.
    private var lifeLine: String? {
        guard let person, let born = person.birthday.flatMap(Self.day) else { return nil }
        let cal = Calendar.current
        if let died = person.deathday.flatMap(Self.day) {
            let age = cal.dateComponents([.year], from: born, to: died).year
            let span = "\(born.formatted(.dateTime.year())) – \(died.formatted(.dateTime.year()))"
            return age.map { "\(span) · aged \($0)" } ?? span
        }
        let age = cal.dateComponents([.year], from: born, to: Date()).year
        let text = "Born \(born.formatted(date: .abbreviated, time: .omitted))"
        return age.map { "\(text) · age \($0)" } ?? text
    }

    private static func day(_ string: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: string)
    }

    private func biography(_ text: String) -> some View {
        Button {
            withAnimation(.harbor()) { expanded.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(text)
                    .font(.system(size: Studio.on ? Studio.bodySize : 15.5))
                    .foregroundStyle(Color.ink.opacity(Studio.on ? 0.72 : 0.86))
                    .lineSpacing(3)
                    .lineLimit(expanded ? nil : 6)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if text.count > 320 {
                    Text(expanded ? "Show less" : "Read more")
                        .font(.system(size: 14, weight: Studio.on ? .medium : .semibold)).foregroundStyle(Color.accent)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Spacing.page)
        .accessibilityHint(expanded ? "Collapses the biography" : "Expands the biography")
    }
}
