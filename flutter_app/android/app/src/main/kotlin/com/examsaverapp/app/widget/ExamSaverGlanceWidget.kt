package com.examsaverapp.app.widget

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.LocalSize
import androidx.glance.action.ActionParameters
import androidx.glance.action.actionParametersOf
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.currentState
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import com.examsaverapp.app.MainActivity
import es.antonborri.home_widget.HomeWidgetGlanceState
import es.antonborri.home_widget.HomeWidgetGlanceStateDefinition
import es.antonborri.home_widget.HomeWidgetLaunchIntent

// Glance's actionStartActivity(Intent) shares one PendingIntent template
// across all cells of a widget and relies on Intent.fillIn() to merge in the
// per-click Intent — but fillIn() does NOT overwrite `data` once the
// template's own (Glance-internal) data URI is set, so a real target URI
// silently never reaches MainActivity that way. Launching directly from an
// ActionCallback bypasses that template/fill-in path entirely, so
// intent.data survives.
class OpenPracticeAction : ActionCallback {
  override suspend fun onAction(
      context: Context,
      glanceId: GlanceId,
      parameters: ActionParameters,
  ) {
    val uriString = parameters[uriKey]
    val intent =
        Intent(context, MainActivity::class.java).apply {
          action = HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION
          if (!uriString.isNullOrEmpty()) data = Uri.parse(uriString)
          flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
    context.startActivity(intent)
  }

  companion object {
    val uriKey = ActionParameters.Key<String>("examsaver_deep_link_uri")
  }
}

// Mirrors lib/core/theme/app_colors.dart — kept in sync by hand since a
// widget extension can't read the Flutter theme at runtime.
private object WidgetColors {
  val primary = Color(0xFF2D3186)
  val streakFire = Color(0xFFFF6B35)
  val accent = Color(0xFF00E5CC)
  val background = Color(0xFFF0F4F8)
  val surface = Color(0xFFFFFFFF)
  val textPrimary = Color(0xFF1A1D3D)
  val textMuted = Color(0xFF6B7280)
}

/// Below this width the widget shows the streak only — a question + options
/// teaser doesn't fit legibly at the smallest Android widget grid cell.
private val MEDIUM_WIDTH_THRESHOLD = 180.dp

class ExamSaverGlanceWidget : GlanceAppWidget() {

  override val stateDefinition = HomeWidgetGlanceStateDefinition()

  override suspend fun provideGlance(context: Context, id: GlanceId) {
    provideContent { GlanceContent(currentState()) }
  }

  @Composable
  private fun GlanceContent(currentState: HomeWidgetGlanceState) {
    val prefs = currentState.preferences

    val streak = prefs.getInt("widget_streak", 0)
    val studiedToday = prefs.getBoolean("widget_studied_today", false)
    val questionText = prefs.getString("widget_question_text", null)
    val materialId = prefs.getString("widget_material_id", null)
    val studySetId = prefs.getString("widget_question_set_id", null)

    val tapUri =
        if (materialId != null) {
          val builder = Uri.parse("examsaver://practice").buildUpon()
              .appendQueryParameter("setId", materialId)
          if (studySetId != null) builder.appendQueryParameter("studySetId", studySetId)
          builder.build()
        } else {
          null
        }

    val isMedium = LocalSize.current.width >= MEDIUM_WIDTH_THRESHOLD

    Box(
        modifier =
            GlanceModifier.fillMaxSize()
                .background(WidgetColors.surface)
                .padding(12.dp)
                .clickable(
                    onClick =
                        actionRunCallback<OpenPracticeAction>(
                            actionParametersOf(
                                OpenPracticeAction.uriKey to (tapUri?.toString() ?: ""),
                            ),
                        ),
                )
    ) {
      Column(modifier = GlanceModifier.fillMaxWidth()) {
        StreakRow(streak = streak, studiedToday = studiedToday)

        if (isMedium) {
          Spacer(modifier = GlanceModifier.height(8.dp))
          Text(
              text = questionText ?: "Practice a quiz to see it here",
              style =
                  TextStyle(
                      fontSize = 13.sp,
                      color = androidx.glance.unit.ColorProvider(WidgetColors.textPrimary),
                  ),
              maxLines = 3,
          )
        }
      }
    }
  }

  @Composable
  private fun StreakRow(streak: Int, studiedToday: Boolean) {
    Row(verticalAlignment = Alignment.Vertical.CenterVertically) {
      Text(
          text = if (studiedToday) "✓" else "🔥", // checkmark / flame
          style =
              TextStyle(
                  fontSize = 16.sp,
                  color =
                      androidx.glance.unit.ColorProvider(
                          if (studiedToday) WidgetColors.accent else WidgetColors.streakFire,
                      ),
              ),
      )
      Spacer(modifier = GlanceModifier.width(6.dp))
      Text(
          text =
              if (streak > 0) "$streak day${if (streak == 1) "" else "s"}" else "Start your streak",
          style =
              TextStyle(
                  fontSize = 15.sp,
                  fontWeight = FontWeight.Bold,
                  color = androidx.glance.unit.ColorProvider(WidgetColors.textPrimary),
              ),
      )
    }
  }
}
