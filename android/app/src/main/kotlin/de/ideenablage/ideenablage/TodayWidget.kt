package de.ideenablage.ideenablage

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.RemoteViews
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

/**
 * Startbildschirm-Widget „Heute“: zeigt die Termine von heute (eigene, abonnierte, Feiertage)
 * als scrollbare Liste. Ist heute nichts, zeigt es die nächsten Termine. Die App legt dafür die
 * kommenden zwei Wochen als JSON ab (siehe today_widget.dart); das Widget sucht sich selbst den
 * heutigen Tag heraus und stellt sich kurz nach Mitternacht selbst neu ein, ohne dass die App läuft.
 */
class TodayWidget : AppWidgetProvider() {
    /** Eine Zeile der Liste. */
    data class Row(val day: String, val title: String, val sub: String, val color: Int)

    /** Was das Widget gerade zeigt. */
    data class Content(val head: String, val todayKey: String, val rows: List<Row>)

    companion object {
        const val ACTION_OPEN_DAY = "de.ideenablage.ideenablage.OPEN_DAY"
        const val EXTRA_DAY = "day"
        private const val ACTION_MIDNIGHT = "de.ideenablage.ideenablage.TODAY_MIDNIGHT"
        private const val PREFS = "today_widget"
        private const val KEY = "data"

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

        /** Liest die abgelegten Daten und sucht die Zeilen für heute (oder die nächsten Termine). */
        fun content(context: Context): Content {
            val today = Calendar.getInstance()
            val todayKey = dayKey(today)
            val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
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
            val shown = if (showUpcoming) all else todays
            val head = SimpleDateFormat(context.getString(R.string.today_head_format), Locale.getDefault()).format(today.time)
            val title = when {
                raw == null -> context.getString(R.string.today_open_app)
                showUpcoming && shown.isEmpty() -> context.getString(R.string.today_nothing, head)
                showUpcoming -> context.getString(R.string.today_upcoming)
                else -> context.getString(R.string.today_head, head)
            }
            val parse = SimpleDateFormat("yyyy-MM-dd", Locale.GERMANY)
            val shortDay = SimpleDateFormat(context.getString(R.string.today_short_day_format), Locale.getDefault())
            val rows = shown.map { (day, it) ->
                val parts = mutableListOf<String>()
                if (showUpcoming) {
                    parts.add(try { shortDay.format(parse.parse(day)!!) } catch (e: Exception) { day })
                }
                parts.add(it.optString("time").ifEmpty { context.getString(R.string.today_all_day) })
                it.optString("where").takeIf { w -> w.isNotEmpty() }?.let { w -> parts.add(w) }
                it.optString("kind").takeIf { k -> k.isNotEmpty() }?.let { k -> parts.add(k) }
                Row(
                    day = day,
                    title = (if (it.optBoolean("done")) "✓ " else "") + it.optString("title"),
                    sub = parts.joinToString(" · "),
                    color = it.optLong("color", 0xFF4F46E5).toInt(),
                )
            }
            return Content(title, todayKey, rows)
        }

        private fun update(context: Context, manager: AppWidgetManager, ids: IntArray) {
            val c = content(context)
            val open = Intent(context, MainActivity::class.java).apply {
                action = ACTION_OPEN_DAY
                putExtra(EXTRA_DAY, c.todayKey)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val pi = PendingIntent.getActivity(
                context, 1, open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            // Vorlage für Klicks auf einzelne Zeilen: der Tag kommt per fillInIntent dazu
            val template = Intent(context, MainActivity::class.java).apply {
                action = ACTION_OPEN_DAY
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val templatePi = PendingIntent.getActivity(
                context, 2, template,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
            )
            for (id in ids) {
                val views = RemoteViews(context.packageName, R.layout.today_widget)
                views.setTextViewText(R.id.today_head, c.head)
                views.setOnClickPendingIntent(R.id.today_root, pi)
                views.setOnClickPendingIntent(R.id.today_head, pi)
                val svc = Intent(context, TodayWidgetService::class.java).apply {
                    putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
                    data = Uri.parse(toUri(Intent.URI_INTENT_SCHEME))
                }
                @Suppress("DEPRECATION")
                views.setRemoteAdapter(R.id.today_list, svc)
                views.setPendingIntentTemplate(R.id.today_list, templatePi)
                manager.updateAppWidget(id, views)
            }
            @Suppress("DEPRECATION")
            manager.notifyAppWidgetViewDataChanged(ids, R.id.today_list)
            scheduleMidnight(context)
        }

        /** Weckt das Widget kurz nach Mitternacht, damit es den neuen Tag zeigt. */
        private fun scheduleMidnight(context: Context) {
            val next = Calendar.getInstance().apply {
                add(Calendar.DAY_OF_YEAR, 1)
                set(Calendar.HOUR_OF_DAY, 0)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 5)
                set(Calendar.MILLISECOND, 0)
            }
            val intent = Intent(context, TodayWidget::class.java).setAction(ACTION_MIDNIGHT)
            val pi = PendingIntent.getBroadcast(
                context, 3, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            // Ungenau genügt: kommt spätestens, wenn das Handy wieder aufwacht
            alarms.set(AlarmManager.RTC, next.timeInMillis, pi)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ACTION_MIDNIGHT,
            Intent.ACTION_DATE_CHANGED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED -> refresh(context)
            else -> super.onReceive(context, intent)
        }
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        update(context, manager, ids)
    }

    override fun onDisabled(context: Context) {
        val intent = Intent(context, TodayWidget::class.java).setAction(ACTION_MIDNIGHT)
        val pi = PendingIntent.getBroadcast(
            context, 3, intent,
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
        )
        if (pi != null) (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(pi)
    }
}
