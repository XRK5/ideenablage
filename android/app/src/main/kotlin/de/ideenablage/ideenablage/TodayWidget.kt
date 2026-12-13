package de.ideenablage.ideenablage

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

/**
 * Startbildschirm-Widget „Heute“: zeigt die Termine von heute (eigene, abonnierte, Feiertage).
 * Ist heute nichts, zeigt es die nächsten Termine. Die App legt dafür die kommenden zwei Wochen
 * als JSON ab (siehe today_widget.dart); das Widget sucht sich selbst den heutigen Tag heraus,
 * damit es auch nach Mitternacht stimmt, ohne dass die App läuft.
 */
class TodayWidget : AppWidgetProvider() {
    companion object {
        const val ACTION_OPEN_DAY = "de.ideenablage.ideenablage.OPEN_DAY"
        const val EXTRA_DAY = "day"
        private const val PREFS = "today_widget"
        private const val KEY = "data"
        private const val ROWS = 6

        fun save(context: Context, json: String) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, json).apply()
            refresh(context)
        }

        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, TodayWidget::class.java))
            if (ids.isNotEmpty()) update(context, manager, ids)
        }

        private fun dayKey(c: Calendar): String = SimpleDateFormat("yyyy-MM-dd", Locale.GERMANY).format(c.time)

        private fun update(context: Context, manager: AppWidgetManager, ids: IntArray) {
            val today = Calendar.getInstance()
            val todayKey = dayKey(today)
            val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
            // (Tag, Zeile) aller Termine ab heute
            val all = mutableListOf<Pair<String, JSONObject>>()
            try {
                if (raw != null) {
                    val days = JSONObject(raw).getJSONArray("days")
                    for (i in 0 until days.length()) {
                        val d = days.getJSONObject(i)
                        val key = d.getString("day")
                        if (key < todayKey) continue
                        val items = d.getJSONArray("items")
                        for (k in 0 until items.length()) all.add(key to items.getJSONObject(k))
                    }
                }
            } catch (e: Exception) {
                all.clear()
            }
            val todays = all.filter { it.first == todayKey }
            val showUpcoming = todays.isEmpty()
            val shown = if (showUpcoming) all.take(ROWS) else todays.take(ROWS)
            val rest = (if (showUpcoming) 0 else todays.size - shown.size).coerceAtLeast(0)
            val head = SimpleDateFormat(context.getString(R.string.today_head_format), Locale.getDefault()).format(today.time)
            val title = when {
                raw == null -> context.getString(R.string.today_open_app)
                showUpcoming && shown.isEmpty() -> context.getString(R.string.today_nothing, head)
                showUpcoming -> context.getString(R.string.today_upcoming)
                else -> context.getString(R.string.today_head, head)
            }

            val open = Intent(context, MainActivity::class.java).apply {
                action = ACTION_OPEN_DAY
                putExtra(EXTRA_DAY, todayKey)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val pi = PendingIntent.getActivity(
                context, 1, open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val rowIds = intArrayOf(R.id.today_row1, R.id.today_row2, R.id.today_row3, R.id.today_row4, R.id.today_row5, R.id.today_row6)
            val barIds = intArrayOf(R.id.today_bar1, R.id.today_bar2, R.id.today_bar3, R.id.today_bar4, R.id.today_bar5, R.id.today_bar6)
            val titleIds = intArrayOf(R.id.today_title1, R.id.today_title2, R.id.today_title3, R.id.today_title4, R.id.today_title5, R.id.today_title6)
            val subIds = intArrayOf(R.id.today_sub1, R.id.today_sub2, R.id.today_sub3, R.id.today_sub4, R.id.today_sub5, R.id.today_sub6)
            val parse = SimpleDateFormat("yyyy-MM-dd", Locale.GERMANY)
            val shortDay = SimpleDateFormat(context.getString(R.string.today_short_day_format), Locale.getDefault())
            for (id in ids) {
                val views = RemoteViews(context.packageName, R.layout.today_widget)
                views.setTextViewText(R.id.today_head, title)
                views.setOnClickPendingIntent(R.id.today_root, pi)
                for (i in 0 until ROWS) {
                    if (i >= shown.size) {
                        views.setViewVisibility(rowIds[i], View.GONE)
                        continue
                    }
                    val (day, it) = shown[i]
                    val parts = mutableListOf<String>()
                    if (showUpcoming) {
                        parts.add(try { shortDay.format(parse.parse(day)!!) } catch (e: Exception) { day })
                    }
                    parts.add(it.optString("time").ifEmpty { context.getString(R.string.today_all_day) })
                    it.optString("where").takeIf { w -> w.isNotEmpty() }?.let { w -> parts.add(w) }
                    it.optString("kind").takeIf { k -> k.isNotEmpty() }?.let { k -> parts.add(k) }
                    views.setViewVisibility(rowIds[i], View.VISIBLE)
                    views.setTextViewText(titleIds[i], (if (it.optBoolean("done")) "✓ " else "") + it.optString("title"))
                    views.setTextViewText(subIds[i], parts.joinToString(" · "))
                    views.setInt(barIds[i], "setBackgroundColor", it.optLong("color", 0xFF4F46E5).toInt())
                }
                if (rest > 0) {
                    views.setViewVisibility(R.id.today_more, View.VISIBLE)
                    views.setTextViewText(R.id.today_more, "+ $rest weitere")
                } else {
                    views.setViewVisibility(R.id.today_more, View.GONE)
                }
                manager.updateAppWidget(id, views)
            }
        }
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        update(context, manager, ids)
    }
}
