import SwiftUI

struct AuthView: View {
    @Bindable var viewModel: AppViewModel

    @State private var email: String = ""
    @State private var password: String = ""
    @State private var region: LucidRegion = .us
    @State private var showPassword: Bool = false

    var body: some View {
        ZStack {
            LucidTheme.backgroundDeep
                .ignoresSafeArea()

            // Subtle ambient champagne glow behind Gravity hero
            RadialGradient(
                colors: [LucidTheme.gold.opacity(0.16), .clear],
                center: .top,
                startRadius: 20,
                endRadius: 360
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 22) {
                    // Brand Wordmark
                    HStack(spacing: 12) {
                        Text("LUCID")
                            .font(.system(size: 13, weight: .bold))
                            .tracking(5)
                            .foregroundStyle(LucidTheme.inkPrimary)
                        Rectangle()
                            .fill(LucidTheme.borderStrong)
                            .frame(width: 1, height: 14)
                        Text("GRAVITY")
                            .font(.system(size: 13, weight: .medium))
                            .tracking(3.5)
                            .foregroundStyle(LucidTheme.goldBright)
                    }
                    .padding(.top, 28)

                    // Aurora Green + Stealth Cutout Stage
                    VStack(spacing: 8) {
                        Image("gravity-green-stealth-cutout")
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 155)
                            .shadow(color: .black.opacity(0.35), radius: 18, y: 12)

                        Text("Native Companion")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(LucidTheme.inkPrimary)

                        Text("Widgets, Control Center & Live Activities talking directly to Lucid gRPC on-device.")
                            .font(.footnote)
                            .foregroundStyle(LucidTheme.inkSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                    }

                    // Sign-in Card
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("LUCID ACCOUNT EMAIL")
                                .font(.caption2.weight(.semibold))
                                .tracking(1.1)
                                .foregroundStyle(LucidTheme.inkMuted)
                            TextField("", text: $email, prompt: Text("Lucid account email").foregroundStyle(LucidTheme.inkMuted))
                                .foregroundStyle(LucidTheme.inkPrimary)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.emailAddress)
                                .textContentType(.username)
                                .padding(12)
                                .background(LucidTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(LucidTheme.borderHairline, lineWidth: 1)
                                )
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("PASSWORD")
                                .font(.caption2.weight(.semibold))
                                .tracking(1.1)
                                .foregroundStyle(LucidTheme.inkMuted)
                            HStack {
                                Group {
                                    if showPassword {
                                        TextField("Password", text: $password)
                                    } else {
                                        SecureField("Password", text: $password)
                                    }
                                }
                                .textContentType(.password)
                                .autocorrectionDisabled()

                                Button(showPassword ? "Hide" : "Show") {
                                    showPassword.toggle()
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LucidTheme.goldBright)
                            }
                            .padding(12)
                            .background(LucidTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(LucidTheme.borderHairline, lineWidth: 1)
                            )
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("REGION")
                                .font(.caption2.weight(.semibold))
                                .tracking(1.1)
                                .foregroundStyle(LucidTheme.inkMuted)
                            Picker("Region", selection: $region) {
                                ForEach(LucidRegion.allCases) { r in
                                    Text(r.displayName).tag(r)
                                }
                            }
                            .pickerStyle(.menu)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(LucidTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(LucidTheme.borderHairline, lineWidth: 1)
                            )
                        }

                        if let err = viewModel.loginError {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.circle.fill")
                                Text(err)
                            }
                            .font(.footnote)
                            .foregroundStyle(LucidTheme.coral)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LucidTheme.coralSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        Button {
                            Task {
                                await viewModel.login(email: email, password: password, region: region)
                            }
                        } label: {
                            HStack {
                                if viewModel.isLoggingIn {
                                    ProgressView()
                                        .tint(.black)
                                }
                                Text(viewModel.isLoggingIn ? "Signing In…" : "Sign In to Lucid")
                                    .font(.headline)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                LinearGradient(
                                    colors: [LucidTheme.goldBright, LucidTheme.gold],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .foregroundStyle(LucidTheme.primaryButtonInk)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(viewModel.isLoggingIn)
                        .padding(.top, 4)

                        Button {
                            viewModel.enterDemoMode(scenario: .normal)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                Text("Preview Aurora Green Gravity Demo")
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(LucidTheme.surfaceSubtle)
                            .foregroundStyle(LucidTheme.inkPrimary)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(LucidTheme.borderHairline, lineWidth: 1)
                            )
                        }
                    }
                    .lucidCard(padding: 18, cornerRadius: 22)

                    Text("Direct Lucid gRPC · \(DirectLucidGRPCClient.host(for: region))")
                        .font(.caption2.monospaced())
                        .foregroundStyle(LucidTheme.inkMuted)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 24)
                }
                .padding(.horizontal, 18)
            }
        }
    }
}
