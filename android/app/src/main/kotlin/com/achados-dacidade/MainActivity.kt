package com.achados_dacidade

import android.Manifest
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        /** Canal de notificação criado pelo app (ver notification_service.dart). */
        private const val CHANNEL_ID = "novos_itens"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "achados/settings")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openNotificationSettings" -> {
                        openNotificationSettings()
                        result.success(null)
                    }
                    "openChannelSettings" -> {
                        openChannelSettings()
                        result.success(null)
                    }
                    "notificationStatus" -> {
                        result.success(notificationStatus())
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Abre a tela de configurações de notificação deste app.
     * Se o aparelho não tiver essa tela (Android antigo ou ROM
     * modificada, ex.: MIUI), cai para a tela de detalhes do app.
     */
    private fun openNotificationSettings() {
        try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                }
            } else {
                appDetailsIntent()
            }
            startActivity(intent)
        } catch (e: Exception) {
            try {
                startActivity(appDetailsIntent())
            } catch (_: Exception) {
                // Sem tela de configurações disponível: ignora.
            }
        }
    }

    /**
     * Estado real das notificações, lido direto do sistema.
     *
     * "permissionGranted" é a fonte autoritativa no Android 13+:
     * a permissão de runtime POST_NOTIFICATIONS. (A consulta
     * areNotificationsEnabled() devolve falso em alguns aparelhos,
     * ex.: MIUI/HyperOS, mesmo com a permissão concedida — por isso
     * ela vai junto só como informação complementar.)
     *
     * "channelImportance" é a importância do canal "novos_itens"
     * (0 = categoria desativada pelo usuário; -1 = canal ainda
     * não criado).
     */
    private fun notificationStatus(): Map<String, Any> {
        val permissionGranted =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                    PackageManager.PERMISSION_GRANTED
            } else {
                true
            }
        val notificationManager =
            getSystemService(NotificationManager::class.java)
        val notificationsEnabled =
            notificationManager?.areNotificationsEnabled() ?: true
        val channelImportance =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                notificationManager
                    ?.getNotificationChannel(CHANNEL_ID)
                    ?.importance ?: -1
            } else {
                -1
            }
        return mapOf(
            "permissionGranted" to permissionGranted,
            "notificationsEnabled" to notificationsEnabled,
            "channelImportance" to channelImportance
        )
    }

    /**
     * Abre as configurações da categoria "Novos itens" (canal de
     * notificação), para o usuário reativá-la se tiver desativado.
     * Se a tela do canal não existir, cai para a tela geral de
     * notificações do app.
     */
    private fun openChannelSettings() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val intent = Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .apply {
                        putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        putExtra(Settings.EXTRA_CHANNEL_ID, CHANNEL_ID)
                    }
                startActivity(intent)
            } else {
                openNotificationSettings()
            }
        } catch (e: Exception) {
            openNotificationSettings()
        }
    }

    private fun appDetailsIntent(): Intent =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.fromParts("package", packageName, null)
        }
}
