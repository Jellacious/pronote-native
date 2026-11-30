import SwiftUI

struct MenusView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var slideOffset: CGFloat = 0
    @State private var slideOpacity: Double = 1
    @State private var isAnimatingWeek: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            if let error = viewModel.errorMessage {
                SectionErrorBanner(message: error, viewModel: viewModel) {
                    await viewModel.loadMenus(forceRefresh: true)
                }
            }

            HStack(spacing: 12) {
                Button {
                    animateWeekShift(direction: -1) {
                        await viewModel.shiftMenusWeek(by: -7)
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("Cette semaine") {
                    viewModel.menusDate = Date()
                    Task { await viewModel.loadMenus(forceRefresh: true) }
                }
                .font(.subheadline.weight(.medium))

                Spacer()

                Button {
                    animateWeekShift(direction: 1) {
                        await viewModel.shiftMenusWeek(by: 7)
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.bordered)
            }
            .disabled(viewModel.isLoading || isAnimatingWeek)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            if viewModel.isLoading && viewModel.menus == nil {
                Spacer()
                ProgressView("Chargement du menu de la cantine…")
                Spacer()
            } else if let snapshot = viewModel.menus, !snapshot.days.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(snapshot.days) { day in
                            MenuDayCardView(day: day)
                        }
                    }
                    .padding(16)
                }
                .refreshable {
                    await viewModel.loadMenus(forceRefresh: true)
                }
                .offset(x: slideOffset)
                .opacity(slideOpacity)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        Image(systemName: "fork.knife")
                            .font(.system(size: 36))
                            .foregroundStyle(.secondary)
                        Text("Aucun menu disponible pour cette semaine")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                }
                .refreshable {
                    await viewModel.loadMenus(forceRefresh: true)
                }
            }
        }
        .clipped()
        .background(AmbientBackground())
        .navigationTitle("Cantine")
    }

    private func animateWeekShift(direction: Int, action: @escaping @MainActor () async -> Void) {
        guard !isAnimatingWeek else { return }
        isAnimatingWeek = true
        let exitX: CGFloat = direction > 0 ? -160 : 160
        let enterX: CGFloat = direction > 0 ? 60 : -60

        withAnimation(.easeIn(duration: 0.14)) {
            slideOffset = exitX
            slideOpacity = 0
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 140_000_000)
            await action()
            slideOffset = enterX
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                slideOffset = 0
                slideOpacity = 1
            }
            isAnimatingWeek = false
        }
    }
}

private struct MenuDayCardView: View {
    let day: MenuDayItem

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day.date)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(dayTitle(day.date))
                    .font(.headline)
                    .foregroundStyle(isToday ? Color.accentColor : Color.primary)
                Spacer()
                if isToday {
                    Text("Aujourd'hui")
                        .font(.caption2.bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.16), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
            }

            if !day.lunch.isEmpty {
                mealBlock(title: "Midi", sections: day.lunch)
            }
            if !day.dinner.isEmpty {
                Divider()
                mealBlock(title: "Soir", sections: day.dinner)
            }
            if day.lunch.isEmpty && day.dinner.isEmpty {
                Text("Pas de service")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isToday ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.07),
                    lineWidth: 1
                )
        )
    }

    private func mealBlock(title: String, sections: [MealSectionItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            ForEach(sections) { sec in
                VStack(alignment: .leading, spacing: 3) {
                    Text(sec.category)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(sec.dishes) { dish in
                        HStack(spacing: 6) {
                            Text(dish.name)
                                .font(.subheadline)
                            ForEach(dish.labels, id: \.self) { lbl in
                                Text(lbl)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.green.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                }
            }
        }
    }

    private func dayTitle(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateFormat = "EEEE d MMM"
        return df.string(from: date).capitalized
    }
}
