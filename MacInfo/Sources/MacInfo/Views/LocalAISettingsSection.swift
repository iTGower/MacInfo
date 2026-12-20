//
//  LocalAISettingsSection.swift
//  MacInfo
//
//  Created by iTGemini on 19.12.2026.
//

import SwiftUI

struct LocalAISettingsSection: View {
    @State private var ai = LocalAIService.shared
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Заголовок секции в стиле SettingsView
            HStack {
                Text("Локальный AI (Colibri)")
                    .font(.headline)
                    .foregroundStyle(.primary)
                
                Spacer()
                
                // Индикатор статуса движка и RAM
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text("\(statusTitle) • \(ai.totalRAMGB) GB RAM")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06), in: Capsule())

                Button {
                    LocalAIChatWindowController.shared.show(attachMetrics: false)
                } label: {
                    Label(L("Чат с AI"), systemImage: "bubble.left.and.text.bubble.right.fill")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(ai.installedModels.isEmpty)
            }
            
            // Карточка настроек в стиле вашего интерфейса
            VStack(alignment: .leading, spacing: 14) {
                // Список доступных моделей
                ForEach(ai.catalog) { model in
                    modelRow(for: model)
                    
                    if model.id != ai.catalog.last?.id {
                        Divider().opacity(0.4)
                    }
                }
                
                // Ошибка, если возникла
                if case .failed(let message) = ai.status {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                
                Divider().opacity(0.4)
                
                // Нижняя панель управления памятью и папкой
                HStack {
                    Button {
                        NSWorkspace.shared.open(ai.modelsFolder)
                    } label: {
                        Label("Папка моделей", systemImage: "folder")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    
                    Spacer()
                    
                    if ai.status == .ready || ai.status == .thinking || ai.status == .starting {
                        Button(role: .destructive) {
                            ai.stopEngine()
                        } label: {
                            Label("Выгрузить из RAM", systemImage: "memorychip")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else if ai.installedModels.contains(ai.selectedModelID) {
                        Button {
                            Task { try? await ai.startEngineIfNeeded() }
                        } label: {
                            Label("Прогреть движок", systemImage: "bolt.fill")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
            
            Text("Все вычисления выполняются локально на процессоре Apple Silicon. Движок автоматически выгружается из памяти через 5 минут простоя.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
    
    // MARK: - Строка отдельной модели
    @ViewBuilder
    private func modelRow(for model: ColibriModelOption) -> some View {
        let isInstalled = ai.installedModels.contains(model.id)
        let isSelected = ai.selectedModelID == model.id
        let isEnoughRAM = ai.totalRAMGB >= model.minRAMGB
        
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                // Радио-кнопка выбора активной модели
                Button {
                    if isInstalled {
                        if ai.selectedModelID != model.id {
                            ai.stopEngine()
                            ai.selectedModelID = model.id
                        }
                    }
                } label: {
                    Image(systemName: isSelected && isInstalled ? "largecircle.fill.circle" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(isSelected && isInstalled ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(!isInstalled)
                
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.title)
                            .font(.subheadline.weight(.medium))
                        
                        Text("\(String(format: "%.1f", model.sizeGB)) GB")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        
                        if !isEnoughRAM {
                            Text("Мало RAM")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                    
                    Text(model.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Spacer()
                
                // Кнопки действия справа
                if case .downloading(let progress) = ai.status, ai.selectedModelID == model.id {
                    HStack(spacing: 8) {
                        Text("\(Int(progress * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        
                        Button {
                            ai.cancelDownload()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                } else if isInstalled {
                    Button(role: .destructive) {
                        ai.removeModel(model)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Удалить модель с диска")
                } else {
                    Button {
                        ai.startDownload(model)
                    } label: {
                        Label("Скачать", systemImage: "arrow.down.circle")
                            .font(.caption)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            
            // Полоса прогресса при активном скачивании
            if case .downloading(let progress) = ai.status, ai.selectedModelID == model.id {
                ProgressView(value: progress, total: 1.0)
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isInstalled && ai.selectedModelID != model.id {
                ai.stopEngine()
                ai.selectedModelID = model.id
            }
        }
    }
    
    // MARK: - Вспомогательные свойства статуса
    private var statusColor: Color {
        switch ai.status {
        case .ready: return .green
        case .starting, .thinking, .downloading: return .blue
        case .failed: return .red
        case .idle: return .gray
        }
    }
    
    private var statusTitle: String {
        switch ai.status {
        case .idle: return "Выгружен"
        case .downloading: return "Загрузка..."
        case .starting: return "Запуск..."
        case .ready: return "Активен"
        case .thinking: return "Генерация..."
        case .failed: return "Ошибка"
        }
    }
}
