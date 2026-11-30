package com.example.tempsens_app

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.widget.RemoteViews

/**
 * Home-screen widget: live temperature and status. Flutter pushes each change
 * (`widgetSnapshot` in lib/main.dart); this only stores and draws the last one,
 * so the widget keeps showing it after the app stops.
 */
class TempWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        manager.updateAppWidget(ids, views(context))
    }

    companion object {
        private const val PREFS = "safedegrees_widget"

        fun save(context: Context, temp: String, status: String, tone: String, detail: String) {
            prefs(context).edit()
                .putString("temp", temp)
                .putString("status", status)
                .putString("tone", tone)
                .putString("detail", detail)
                .apply()
            updateAll(context)
        }

        /** Keeps the last reading but says it is no longer live. */
        fun markStopped(context: Context) {
            val p = prefs(context)
            save(
                context,
                temp = p.getString("temp", null) ?: "--°",
                status = "Not monitoring",
                tone = "off",
                detail = "Open SafeDegrees to resume",
            )
        }

        fun count(context: Context): Int = ids(context).size

        fun canPin(context: Context): Boolean =
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                AppWidgetManager.getInstance(context).isRequestPinAppWidgetSupported

        /** Asks the launcher to place the widget; it shows its own confirmation. */
        fun pin(context: Context): Boolean =
            canPin(context) &&
                AppWidgetManager.getInstance(context)
                    .requestPinAppWidget(ComponentName(context, TempWidget::class.java), null, null)

        private fun updateAll(context: Context) {
            val ids = ids(context)
            if (ids.isNotEmpty()) {
                AppWidgetManager.getInstance(context).updateAppWidget(ids, views(context))
            }
        }

        private fun ids(context: Context): IntArray =
            AppWidgetManager.getInstance(context)
                .getAppWidgetIds(ComponentName(context, TempWidget::class.java))

        private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        private fun views(context: Context): RemoteViews {
            val p = prefs(context)
            val v = RemoteViews(context.packageName, R.layout.temp_widget)
            v.setTextViewText(R.id.widget_temp, p.getString("temp", null) ?: "--°")
            v.setTextViewText(R.id.widget_status, p.getString("status", null) ?: "Not connected")
            v.setTextViewText(R.id.widget_detail, p.getString("detail", null) ?: "Open SafeDegrees")
            val color = when (p.getString("tone", null)) {
                "hot" -> R.color.widget_hot
                "cold" -> R.color.widget_cold
                "normal" -> R.color.widget_normal
                else -> R.color.widget_off
            }
            for (id in intArrayOf(R.id.widget_dot, R.id.widget_status)) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    // Resolved by the launcher, so it follows light/dark live.
                    v.setColorStateList(id, "setTextColor", color)
                } else {
                    v.setTextColor(id, context.getColor(color))
                }
            }
            v.setOnClickPendingIntent(R.id.widget_root, MonitorService.openApp(context))
            return v
        }
    }
}
