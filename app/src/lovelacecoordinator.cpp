#include "helmsmani18n.h"
#include "lovelacecoordinator.h"
#include "hasscamerastream.h"
#include "hasswebsocket.h"
#include "helmsmanlog.h"

#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonArray>
#include <QJsonValue>
#include <QStandardPaths>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QImageReader>
#include <QBuffer>
#include <QCryptographicHash>
#include <QDateTime>
#include <QUrl>
#include <QUrlQuery>
#include <QDebug>
#include <QSslError>
#include <QTimer>
#include <QDesktopServices>
#include <QGuiApplication>
#include <QRegularExpression>
#include <QScreen>
#include <QPair>
#include <QSet>
#include <algorithm>

namespace {

const char *kClientName = "Helmsman";
const int kOptimisticTimeoutMs = 10000;
const int kPendingTimerMs = 500;
// MediaPlayerEntityFeature.BROWSE_MEDIA in Home Assistant core.
const int kMediaPlayerBrowseMedia = 1 << 17;
const char kLocalMediaBrowserId[] = "__local__";

bool looksLikeImageMedia(const QString &path, const QString &mimeLower)
{
    if (mimeLower.startsWith(QLatin1String("image/")))
        return true;
    const QString lower = path.toLower();
    return lower.endsWith(QLatin1String(".jpg"))
            || lower.endsWith(QLatin1String(".jpeg"))
            || lower.endsWith(QLatin1String(".png"))
            || lower.endsWith(QLatin1String(".gif"))
            || lower.endsWith(QLatin1String(".webp"))
            || lower.endsWith(QLatin1String(".bmp"));
}

QString conditionEntityId(const QVariantMap &cond)
{
    QString entityId = cond.value(QStringLiteral("entity")).toString();
    if (entityId.isEmpty())
        entityId = cond.value(QStringLiteral("entity_id")).toString();
    return entityId;
}

// Width in CSS pixels, which is what Lovelace screen conditions compare with.
double screenCssWidth()
{
    const QScreen *screen = QGuiApplication::primaryScreen();
    if (!screen || screen->physicalDotsPerInch() <= 0)
        return 0;
    return screen->size().width() * 160.0 / screen->physicalDotsPerInch();
}

// Covers the width queries the Lovelace editor writes for phone, tablet and
// desktop. Anything else counts as a match, so unknown queries hide nothing.
bool mediaQueryMatches(const QString &query)
{
    const double width = screenCssWidth();
    if (query.trimmed().isEmpty() || width <= 0)
        return true;
    static const QRegularExpression bound(
                QStringLiteral("\\((min|max)-width:\\s*([0-9.]+)px\\)"));
    const QStringList alternatives = query.split(QLatin1Char(','));
    for (int i = 0; i < alternatives.size(); ++i) {
        bool ok = true;
        QRegularExpressionMatchIterator it = bound.globalMatch(alternatives.at(i));
        while (it.hasNext()) {
            const QRegularExpressionMatch match = it.next();
            const double limit = match.captured(2).toDouble();
            if (match.captured(1) == QLatin1String("min") ? width < limit : width > limit)
                ok = false;
        }
        if (ok)
            return true;
    }
    return false;
}

QString domainOfEntity(const QString &entityId)
{
    const int dot = entityId.indexOf(QLatin1Char('.'));
    if (dot <= 0)
        return QString();
    return entityId.left(dot);
}

QString objectIdOf(const QString &entityId)
{
    const int dot = entityId.indexOf(QLatin1Char('.'));
    if (dot < 0)
        return entityId;
    return entityId.mid(dot + 1);
}

bool registryFlagged(const QVariantMap &entry, const QString &key)
{
    const QVariant flagged = entry.value(key);
    if (!flagged.isValid() || flagged.isNull())
        return false;
    return !flagged.toString().isEmpty();
}

bool registryDisabled(const QVariantMap &entry)
{
    return registryFlagged(entry, QStringLiteral("disabled_by"));
}

bool registryHidden(const QVariantMap &entry)
{
    return registryFlagged(entry, QStringLiteral("hidden_by"));
}

int relatedRank(const QString &domain)
{
    if (domain == QLatin1String("switch")
            || domain == QLatin1String("light")
            || domain == QLatin1String("lock")
            || domain == QLatin1String("cover")
            || domain == QLatin1String("fan")
            || domain == QLatin1String("siren")
            || domain == QLatin1String("button")
            || domain == QLatin1String("input_boolean")
            || domain == QLatin1String("input_button")
            || domain == QLatin1String("number")
            || domain == QLatin1String("input_number")
            || domain == QLatin1String("select")
            || domain == QLatin1String("input_select")
            || domain == QLatin1String("valve")
            || domain == QLatin1String("remote"))
        return 0;
    if (domain == QLatin1String("binary_sensor"))
        return 1;
    if (domain == QLatin1String("sensor"))
        return 2;
    if (domain == QLatin1String("camera")
            || domain == QLatin1String("media_player")
            || domain == QLatin1String("alarm_control_panel"))
        return 3;
    return 4;
}

bool domainIsToggleable(const QString &domain)
{
    return domain == QLatin1String("light")
            || domain == QLatin1String("switch")
            || domain == QLatin1String("fan")
            || domain == QLatin1String("input_boolean")
            || domain == QLatin1String("cover")
            || domain == QLatin1String("lock")
            || domain == QLatin1String("climate")
            || domain == QLatin1String("media_player")
            || domain == QLatin1String("humidifier")
            || domain == QLatin1String("siren")
            || domain == QLatin1String("vacuum")
            || domain == QLatin1String("remote")
            || domain == QLatin1String("automation")
            || domain == QLatin1String("script")
            || domain == QLatin1String("scene")
            || domain == QLatin1String("group")
            || domain == QLatin1String("input_button")
            || domain == QLatin1String("button")
            || domain == QLatin1String("valve")
            || domain == QLatin1String("water_heater")
            || domain == QLatin1String("alarm_control_panel");
}

QString defaultIconForDomain(const QString &domain)
{
    if (domain == QLatin1String("light"))
        return QStringLiteral("mdi:lightbulb");
    if (domain == QLatin1String("switch"))
        return QStringLiteral("mdi:toggle-switch");
    if (domain == QLatin1String("climate"))
        return QStringLiteral("mdi:thermostat");
    if (domain == QLatin1String("sensor"))
        return QStringLiteral("mdi:eye");
    if (domain == QLatin1String("binary_sensor"))
        return QStringLiteral("mdi:checkbox-marked-circle");
    if (domain == QLatin1String("cover"))
        return QStringLiteral("mdi:window-shutter");
    if (domain == QLatin1String("fan"))
        return QStringLiteral("mdi:fan");
    if (domain == QLatin1String("lock"))
        return QStringLiteral("mdi:lock");
    if (domain == QLatin1String("media_player"))
        return QStringLiteral("mdi:cast");
    if (domain == QLatin1String("camera"))
        return QStringLiteral("mdi:webcam");
    if (domain == QLatin1String("weather"))
        return QStringLiteral("mdi:weather-partly-cloudy");
    if (domain == QLatin1String("alarm_control_panel"))
        return QStringLiteral("mdi:shield-home");
    if (domain == QLatin1String("script"))
        return QStringLiteral("mdi:script-text");
    if (domain == QLatin1String("scene"))
        return QStringLiteral("mdi:palette");
    if (domain == QLatin1String("person"))
        return QStringLiteral("mdi:account");
    if (domain == QLatin1String("device_tracker"))
        return QStringLiteral("mdi:map-marker");
    if (domain == QLatin1String("todo"))
        return QStringLiteral("mdi:clipboard-list");
    if (domain == QLatin1String("calendar"))
        return QStringLiteral("mdi:calendar");
    if (domain == QLatin1String("humidifier"))
        return QStringLiteral("mdi:air-humidifier");
    if (domain == QLatin1String("plant"))
        return QStringLiteral("mdi:flower");
    return QStringLiteral("mdi:bookmark");
}

int gridColumnsOf(const QVariantMap &card)
{
    const QVariantMap options = card.value(QStringLiteral("grid_options")).toMap();
    if (options.contains(QStringLiteral("columns"))) {
        const QVariant columns = options.value(QStringLiteral("columns"));
        if (columns.toString() == QLatin1String("full"))
            return 12;
        const int n = columns.toInt();
        if (n > 0)
            return qBound(1, n, 48);
    }
    const QVariantMap legacy = card.value(QStringLiteral("layout_options")).toMap();
    if (legacy.contains(QStringLiteral("grid_columns")))
        return qBound(1, legacy.value(QStringLiteral("grid_columns")).toInt(), 48);
    const QString type = card.value(QStringLiteral("type")).toString();
    if (type == QLatin1String("tile") || type == QLatin1String("button")
            || type == QLatin1String("sensor") || type == QLatin1String("gauge")
            || type == QLatin1String("entity"))
        return 6;
    if (type == QLatin1String("heading"))
        return 12;
    return 12;
}

int gridRowsOf(const QVariantMap &card)
{
    const QVariantMap options = card.value(QStringLiteral("grid_options")).toMap();
    if (options.contains(QStringLiteral("rows"))) {
        const QVariant rows = options.value(QStringLiteral("rows"));
        if (rows.toString() == QLatin1String("auto"))
            return 0;
        const int n = rows.toInt();
        if (n > 0)
            return n;
    }
    if (options.contains(QStringLiteral("min_rows"))) {
        const int n = options.value(QStringLiteral("min_rows")).toInt();
        if (n > 0)
            return n;
    }
    const QVariantMap legacy = card.value(QStringLiteral("layout_options")).toMap();
    if (legacy.contains(QStringLiteral("grid_rows"))) {
        const int n = legacy.value(QStringLiteral("grid_rows")).toInt();
        if (n > 0)
            return n;
    }
    return 0;
}

QString iconEntryDefault(const QVariantMap &entry, const QString &state)
{
    if (!state.isEmpty()) {
        const QVariantMap states = entry.value(QStringLiteral("state")).toMap();
        const QString byState = states.value(state).toString();
        if (!byState.isEmpty())
            return byState;
    }
    return entry.value(QStringLiteral("default")).toString();
}

QVariantList variantListOf(const QVariant &value)
{
    if (value.type() == QVariant::List)
        return value.toList();
    if (value.type() == QVariant::StringList) {
        QVariantList out;
        const QStringList strings = value.toStringList();
        for (int i = 0; i < strings.size(); ++i)
            out.append(strings.at(i));
        return out;
    }
    if (value.isValid() && !value.isNull())
        return QVariantList() << value;
    return QVariantList();
}

QVariantList todoItemListOf(const QVariant &result)
{
    if (result.type() == QVariant::Map) {
        const QVariant items = result.toMap().value(QStringLiteral("items"));
        if (items.isValid())
            return variantListOf(items);
    }
    if (result.type() == QVariant::List)
        return result.toList();
    return QVariantList();
}

QString dashboardUrlPath(const QVariantMap &dashboard)
{
    QString path = dashboard.value(QStringLiteral("url_path")).toString();
    if (path.isEmpty())
        path = dashboard.value(QStringLiteral("path")).toString();
    if (path == QLatin1String("lovelace") || path == QLatin1String("null"))
        path.clear();
    return path;
}

// Built-in Home Assistant pages that already have another entry point. The
// switcher only appends add-ons and custom sidebar panels from get_panels.
bool isBuiltInPanelPath(const QString &path)
{
    return path == QLatin1String("lovelace")
            || path == QLatin1String("home")
            || path == QLatin1String("energy")
            || path == QLatin1String("map")
            || path == QLatin1String("logbook")
            || path == QLatin1String("history")
            || path == QLatin1String("media-browser")
            || path == QLatin1String("todo")
            || path == QLatin1String("config")
            || path == QLatin1String("developer-tools")
            || path == QLatin1String("profile")
            || path == QLatin1String("hassio")
            || path == QLatin1String("app")
            || path == QLatin1String("my")
            || path == QLatin1String("notfound")
            || path == QLatin1String("light")
            || path == QLatin1String("climate")
            || path == QLatin1String("security");
}

bool panelShowsInSidebar(const QVariantMap &panel)
{
    if (panel.contains(QStringLiteral("show_in_sidebar"))
            && !panel.value(QStringLiteral("show_in_sidebar")).toBool())
        return false;
    return true;
}

QString panelUrlPath(const QString &key, const QVariantMap &panel)
{
    const QString path = panel.value(QStringLiteral("url_path")).toString();
    return path.isEmpty() ? key : path;
}

QString panelComponentName(const QString &path, const QVariantMap &panels)
{
    if (panels.contains(path))
        return panels.value(path).toMap().value(QStringLiteral("component_name")).toString();
    QVariantMap::const_iterator it = panels.constBegin();
    for (; it != panels.constEnd(); ++it) {
        const QVariantMap panel = it.value().toMap();
        if (panelUrlPath(it.key(), panel) == path)
            return panel.value(QStringLiteral("component_name")).toString();
    }
    return QString();
}

QVariantMap panelByPath(const QString &path, const QVariantMap &panels)
{
    if (panels.contains(path))
        return panels.value(path).toMap();
    QVariantMap::const_iterator it = panels.constBegin();
    for (; it != panels.constEnd(); ++it) {
        const QVariantMap panel = it.value().toMap();
        if (panelUrlPath(it.key(), panel) == path)
            return panel;
    }
    return QVariantMap();
}

// Lovelace edit mode is on the dashboard list for extra dashboards, and on
// the panel config for the built-in one (panel key "lovelace").
QString panelConfigMode(const QString &path, const QVariantMap &panels)
{
    const QString key = path.isEmpty() ? QStringLiteral("lovelace") : path;
    const QVariantMap panel = panelByPath(key, panels);
    if (panel.isEmpty())
        return QString();
    const QString fromConfig = panel.value(QStringLiteral("config")).toMap()
            .value(QStringLiteral("mode")).toString();
    if (!fromConfig.isEmpty())
        return fromConfig;
    return panel.value(QStringLiteral("mode")).toString();
}

QString iframeUrlFromPanel(const QVariantMap &panel)
{
    if (panel.value(QStringLiteral("component_name")).toString() != QLatin1String("iframe"))
        return QString();
    return panel.value(QStringLiteral("config")).toMap().value(QStringLiteral("url")).toString().trimmed();
}

QString addonSlugFromPanel(const QVariantMap &panel, const QString &path)
{
    const QString component = panel.value(QStringLiteral("component_name")).toString();
    const QVariantMap config = panel.value(QStringLiteral("config")).toMap();
    if (component == QLatin1String("app")) {
        const QString addon = config.value(QStringLiteral("addon")).toString().trimmed();
        return addon.isEmpty() ? path : addon;
    }
    if (component == QLatin1String("hassio")) {
        const QString ingress = config.value(QStringLiteral("ingress")).toString().trimmed();
        return ingress.isEmpty() ? path : ingress;
    }
    return QString();
}

QString supervisorDataString(const QVariant &result, const QString &key)
{
    const QVariantMap map = result.toMap();
    const QString direct = map.value(key).toString().trimmed();
    if (!direct.isEmpty())
        return direct;
    return map.value(QStringLiteral("data")).toMap().value(key).toString().trimmed();
}

QString normalizeOpenedWebPath(const QString &url)
{
    const QString trimmed = url.trimmed();
    if (trimmed.startsWith(QLatin1String("homeassistant://")))
        return QLatin1Char('/') + trimmed.mid(16);
    return trimmed;
}

bool isLovelacePanelComponent(const QString &component)
{
    return component.isEmpty() || component == QLatin1String("lovelace");
}

QString normalizeDashboardPath(const QString &path)
{
    if (path == QLatin1String("lovelace") || path == QLatin1String("null"))
        return QString();
    return path;
}

// A missing or partial frontend payload must not wipe a panel we already
// know, or the next native open snaps to the generated Overview.
bool takeFrontendDefaultPanel(const QVariant &result, QString *panel)
{
    const QVariantMap envelope = result.toMap();
    if (!envelope.contains(QStringLiteral("value")))
        return false;
    const QVariant value = envelope.value(QStringLiteral("value"));
    if (!value.isValid() || value.isNull()) {
        panel->clear();
        return true;
    }
    const QVariantMap core = value.toMap();
    if (!core.contains(QStringLiteral("default_panel")))
        return false;
    *panel = core.value(QStringLiteral("default_panel")).toString();
    return true;
}

QVariantMap configMapFromResult(const QVariant &result)
{
    QVariantMap map = result.toMap();
    if (!map.isEmpty())
        return map;
    if (result.type() == QVariant::String) {
        const QByteArray json = result.toString().trimmed().toUtf8();
        if (!json.isEmpty()) {
            const QJsonDocument doc = QJsonDocument::fromJson(json);
            if (doc.isObject())
                return doc.object().toVariantMap();
        }
    }
    return map;
}

QString strategyTypeOf(const QVariantMap &object)
{
    const QVariant strategy = object.value(QStringLiteral("strategy"));
    if (strategy.type() == QVariant::String)
        return strategy.toString();
    return strategy.toMap().value(QStringLiteral("type")).toString();
}

// Mirrors HA map-view-strategy: a full-bleed panel with one show-all map card.
QVariantMap generateMapStrategyView(const QVariantMap &strategy)
{
    QVariantMap card;
    card.insert(QStringLiteral("type"), QStringLiteral("map"));
    card.insert(QStringLiteral("auto_fit"), true);
    card.insert(QStringLiteral("show_all"), true);

    QVariantMap view;
    view.insert(QStringLiteral("type"), QStringLiteral("panel"));
    const QString title = strategy.value(QStringLiteral("title")).toString();
    view.insert(QStringLiteral("title"),
                title.isEmpty() ? QStringLiteral("Map") : title);
    const QString icon = strategy.value(QStringLiteral("icon")).toString();
    view.insert(QStringLiteral("icon"),
                icon.isEmpty() ? QStringLiteral("mdi:map") : icon);
    view.insert(QStringLiteral("cards"), QVariantList() << card);
    return view;
}

bool isExpandableStrategyType(const QString &type)
{
    return type == QLatin1String("map")
            || type == QLatin1String("areas")
            || type == QLatin1String("home");
}

QVariantMap expandLovelaceStrategies(QVariantMap config)
{
    QVariantMap mapStrategy;
    mapStrategy.insert(QStringLiteral("type"), QStringLiteral("map"));

    const QString dashType = strategyTypeOf(config);
    if (dashType == QLatin1String("map")) {
        QVariantMap strategy = config.value(QStringLiteral("strategy")).toMap();
        if (strategy.isEmpty())
            strategy = mapStrategy;
        config.insert(QStringLiteral("views"),
                      QVariantList() << generateMapStrategyView(strategy));
        config.remove(QStringLiteral("strategy"));
        return config;
    }
    // home / areas strategies need registries; leave the strategy marker so
    // applyConfig can fall through to the area-aware generated overview.
    if (dashType == QLatin1String("home") || dashType == QLatin1String("areas"))
        return config;

    QVariantList views = variantListOf(config.value(QStringLiteral("views")));
    bool changed = false;
    for (int i = 0; i < views.size(); ++i) {
        QVariantMap view = views.at(i).toMap();
        if (strategyTypeOf(view) != QLatin1String("map"))
            continue;
        QVariantMap strategy = view.value(QStringLiteral("strategy")).toMap();
        if (strategy.isEmpty())
            strategy = mapStrategy;
        QVariantMap generated = generateMapStrategyView(strategy);
        const QString title = view.value(QStringLiteral("title")).toString();
        if (!title.isEmpty())
            generated.insert(QStringLiteral("title"), title);
        const QString icon = view.value(QStringLiteral("icon")).toString();
        if (!icon.isEmpty())
            generated.insert(QStringLiteral("icon"), icon);
        const QString path = view.value(QStringLiteral("path")).toString();
        if (!path.isEmpty())
            generated.insert(QStringLiteral("path"), path);
        views[i] = generated;
        changed = true;
    }
    if (changed)
        config.insert(QStringLiteral("views"), views);
    return config;
}

bool configHasRenderableViews(const QVariant &result)
{
    QVariantMap map = configMapFromResult(result);
    QVariantList views = variantListOf(map.value(QStringLiteral("views")));
    if (views.isEmpty() && result.type() == QVariant::List)
        views = result.toList();
    if (!views.isEmpty()) {
        for (int i = 0; i < views.size(); ++i) {
            const QVariantMap view = views.at(i).toMap();
            if (!variantListOf(view.value(QStringLiteral("cards"))).isEmpty()
                    || !variantListOf(view.value(QStringLiteral("sections"))).isEmpty()
                    || isExpandableStrategyType(strategyTypeOf(view)))
                return true;
        }
    }
    // Dashboard strategy (e.g. type: map / home / areas) has no views until
    // we expand it or generate an overview.
    return isExpandableStrategyType(strategyTypeOf(map));
}

bool isConfigNotFound(const QVariantMap &error)
{
    const QString code = error.value(QStringLiteral("code")).toString();
    if (code == QLatin1String("config_not_found"))
        return true;
    const QString message = error.value(QStringLiteral("message")).toString();
    return message.contains(QStringLiteral("No config found"), Qt::CaseInsensitive)
            || message.startsWith(QStringLiteral("Unknown config specified"));
}

bool skipGeneratedDomain(const QString &domain)
{
    return domain == QLatin1String("persistent_notification")
            || domain == QLatin1String("sun")
            || domain == QLatin1String("zone")
            || domain == QLatin1String("conversation")
            || domain == QLatin1String("stt")
            || domain == QLatin1String("tts")
            || domain == QLatin1String("wake_word")
            || domain == QLatin1String("assist_satellite")
            || domain == QLatin1String("tag")
            || domain == QLatin1String("event")
            || domain == QLatin1String("update");
}

QString headingForDomain(const QString &domain)
{
    if (domain == QLatin1String("light"))
        return QStringLiteral("Lights");
    if (domain == QLatin1String("switch"))
        return QStringLiteral("Switches");
    if (domain == QLatin1String("binary_sensor"))
        return QStringLiteral("Binary sensors");
    if (domain == QLatin1String("media_player"))
        return QStringLiteral("Media players");
    if (domain == QLatin1String("climate"))
        return QStringLiteral("Climate");
    if (domain == QLatin1String("cover"))
        return QStringLiteral("Covers");
    if (domain == QLatin1String("sensor"))
        return QStringLiteral("Sensors");
    if (domain == QLatin1String("alarm_control_panel"))
        return QStringLiteral("Alarms");
    if (domain == QLatin1String("device_tracker"))
        return QStringLiteral("Devices");
    QString heading = domain;
    heading.replace(QLatin1Char('_'), QLatin1Char(' '));
    if (!heading.isEmpty())
        heading[0] = heading.at(0).toUpper();
    return heading;
}

const QStringList &generatedDomainOrder()
{
    static const QStringList order = QStringList()
            << QStringLiteral("light")
            << QStringLiteral("switch")
            << QStringLiteral("fan")
            << QStringLiteral("cover")
            << QStringLiteral("climate")
            << QStringLiteral("lock")
            << QStringLiteral("alarm_control_panel")
            << QStringLiteral("media_player")
            << QStringLiteral("vacuum")
            << QStringLiteral("humidifier")
            << QStringLiteral("water_heater")
            << QStringLiteral("camera")
            << QStringLiteral("weather")
            << QStringLiteral("scene")
            << QStringLiteral("script")
            << QStringLiteral("automation")
            << QStringLiteral("input_boolean")
            << QStringLiteral("input_button")
            << QStringLiteral("button")
            << QStringLiteral("person")
            << QStringLiteral("device_tracker")
            << QStringLiteral("binary_sensor")
            << QStringLiteral("sensor")
            << QStringLiteral("todo")
            << QStringLiteral("calendar")
            << QStringLiteral("plant");
    return order;
}

QStringList stringListOf(const QVariant &value)
{
    QStringList out;
    if (value.type() == QVariant::StringList)
        return value.toStringList();
    if (value.type() == QVariant::String) {
        const QString s = value.toString();
        if (!s.isEmpty())
            out.append(s);
        return out;
    }
    const QVariantList list = variantListOf(value);
    for (int i = 0; i < list.size(); ++i) {
        const QString s = list.at(i).toString();
        if (!s.isEmpty())
            out.append(s);
        else if (list.at(i).type() == QVariant::Map) {
            const QString entity = list.at(i).toMap().value(QStringLiteral("entity")).toString();
            if (!entity.isEmpty())
                out.append(entity);
        }
    }
    return out;
}

bool variantValuesClose(const QVariant &expected, const QVariant &actual)
{
    bool okExpected = false;
    bool okActual = false;
    const double expectedNumber = expected.toDouble(&okExpected);
    const double actualNumber = actual.toDouble(&okActual);
    if (okExpected && okActual)
        return qAbs(expectedNumber - actualNumber) < 1.5;
    return expected.toString() == actual.toString();
}

bool transitionalStateMatches(const QString &expected, const QString &actual)
{
    if (expected.isEmpty())
        return false;
    if (actual == expected)
        return true;
    if (expected == QLatin1String("open"))
        return actual == QLatin1String("opening");
    if (expected == QLatin1String("closed"))
        return actual == QLatin1String("closing");
    if (expected == QLatin1String("opening"))
        return actual == QLatin1String("open") || actual == QLatin1String("opening");
    if (expected == QLatin1String("closing"))
        return actual == QLatin1String("closed") || actual == QLatin1String("closing");
    if (expected == QLatin1String("unlocked"))
        return actual == QLatin1String("unlocking");
    if (expected == QLatin1String("locked"))
        return actual == QLatin1String("locking");
    if (expected == QLatin1String("on"))
        return actual == QLatin1String("playing") || actual == QLatin1String("active");
    return false;
}

} // namespace

LovelaceCoordinator::LovelaceCoordinator(QObject *parent)
    : QObject(parent)
    , m_socket(0)
    , m_nam(new QNetworkAccessManager(this))
    , m_cameraStream(new HassCameraStream(this))
    , m_ignoreSslErrors(false)
    , m_wantRunning(false)
    , m_liveUpdates(true)
    , m_ready(false)
    , m_busy(false)
    , m_statesLoaded(false)
    , m_configLoaded(false)
    , m_configFallbackTried(false)
    , m_pendingGenerated(false)
    , m_generatedConfig(false)
    , m_userIsAdmin(false)
    , m_statesRevision(0)
    , m_currentViewIndex(0)
    , m_configsRevision(0)
    , m_getStatesId(0)
    , m_subscribeStatesId(0)
    , m_subscribeLovelaceId(0)
    , m_subscribePanelsId(0)
    , m_dashboardsId(0)
    , m_panelsId(0)
    , m_panelConfigId(0)
    , m_configId(0)
    , m_userIdReq(0)
    , m_frontendUserDataId(0)
    , m_frontendSystemDataId(0)
    , m_areasId(0)
    , m_entityRegistryId(0)
    , m_deviceRegistryId(0)
    , m_subscribeDevicesId(0)
    , m_entityComponentIconsId(0)
    , m_entityIconsId(0)
    , m_subscribeRegistryId(0)
    , m_energyId(0)
    , m_ingressAddonInfoId(0)
    , m_ingressSessionId(0)
    , m_ingressValidateId(0)
    , m_initialDashboardSelected(false)
    , m_defaultsReady(false)
    , m_explicitDashboard(false)
    , m_startupHold(false)
    , m_pendingWebChromeless(false)
    , m_needsBroadStateBump(false)
{
    m_pendingTimer.setInterval(kPendingTimerMs);
    connect(&m_pendingTimer, SIGNAL(timeout()), this, SLOT(onPendingTimeout()));
}

LovelaceCoordinator::~LovelaceCoordinator()
{
}

void LovelaceCoordinator::setWebsocket(HassWebsocket *socket)
{
    if (m_socket == socket)
        return;
    if (m_socket)
        disconnect(m_socket, 0, this, 0);
    m_socket = socket;
    if (!m_socket)
        return;
    connect(m_socket, SIGNAL(connectionReady()), this, SLOT(onConnectionReady()));
    connect(m_socket, SIGNAL(connectionFailed(QString)),
            this, SLOT(onConnectionFailed(QString)));
    connect(m_socket, SIGNAL(authenticatedChanged()), this, SLOT(onAuthenticatedChanged()));
    connect(m_socket, SIGNAL(resultReceived(int,bool,QVariant,QVariantMap)),
            this, SLOT(onResultReceived(int,bool,QVariant,QVariantMap)));
    connect(m_socket, SIGNAL(eventReceived(int,QVariantMap)),
            this, SLOT(onEventReceived(int,QVariantMap)));
}

void LovelaceCoordinator::configure(const QString &baseUrl,
                                    const QString &accessToken,
                                    bool ignoreSslErrors)
{
    m_baseUrl = baseUrl;
    m_accessToken = accessToken;
    m_ignoreSslErrors = ignoreSslErrors;
    if (m_cameraStream)
        m_cameraStream->configure(baseUrl, accessToken, ignoreSslErrors);
}

bool LovelaceCoordinator::ready() const { return m_ready; }
bool LovelaceCoordinator::busy() const { return m_busy; }
bool LovelaceCoordinator::connected() const { return m_socket && m_socket->connected(); }
QString LovelaceCoordinator::lastError() const { return m_lastError; }
QVariantList LovelaceCoordinator::dashboards() const { return m_dashboards; }
QVariantList LovelaceCoordinator::switcherItems() const { return m_switcherItems; }
QString LovelaceCoordinator::currentUrlPath() const { return m_currentUrlPath; }

QString LovelaceCoordinator::defaultUrlPath() const
{
    const QString path = !m_userDefaultPanel.isEmpty()
            ? m_userDefaultPanel : m_systemDefaultPanel;
    return normalizeDashboardPath(path);
}

bool LovelaceCoordinator::defaultsReady() const { return m_defaultsReady; }
bool LovelaceCoordinator::explicitDashboard() const { return m_explicitDashboard; }

bool LovelaceCoordinator::isDefaultDashboardPath(const QString &path) const
{
    return normalizeDashboardPath(path) == defaultUrlPath();
}
QVariantMap LovelaceCoordinator::currentConfig() const { return m_currentConfig; }
QVariantList LovelaceCoordinator::views() const { return m_views; }
int LovelaceCoordinator::currentViewIndex() const { return m_currentViewIndex; }
QVariantMap LovelaceCoordinator::currentView() const
{
    if (m_currentViewIndex < 0 || m_currentViewIndex >= m_views.size())
        return QVariantMap();
    return m_views.at(m_currentViewIndex).toMap();
}
int LovelaceCoordinator::configsRevision() const { return m_configsRevision; }
int LovelaceCoordinator::statesRevision() const { return m_statesRevision; }

QString LovelaceCoordinator::normalizedUrlPath(const QString &path) const
{
    return normalizeDashboardPath(path);
}

QVariantList LovelaceCoordinator::viewsForPath(const QString &path) const
{
    const QString key = normalizeDashboardPath(path);
    if (m_viewsByPath.contains(key))
        return m_viewsByPath.value(key);
    if (key == m_currentUrlPath)
        return m_views;
    return QVariantList();
}

bool LovelaceCoordinator::pathConfigReady(const QString &path) const
{
    const QString key = normalizeDashboardPath(path);
    if (m_viewsByPath.contains(key))
        return !m_viewsByPath.value(key).isEmpty() || m_configByPath.contains(key);
    return key == m_currentUrlPath && m_configLoaded;
}

bool LovelaceCoordinator::canEditDashboard(const QString &path) const
{
    if (!m_userIsAdmin)
        return false;
    const QString key = normalizeDashboardPath(path);
    QString mode;
    for (int i = 0; i < m_dashboards.size(); ++i) {
        const QVariantMap dash = m_dashboards.at(i).toMap();
        if (dashboardUrlPath(dash) != key)
            continue;
        mode = dash.value(QStringLiteral("mode")).toString();
        if (!mode.isEmpty())
            break;
    }
    if (mode.isEmpty())
        mode = panelConfigMode(key, m_panels);
    return mode == QLatin1String("storage");
}

bool LovelaceCoordinator::stampDashboardModes()
{
    bool changed = false;
    for (int i = 0; i < m_dashboards.size(); ++i) {
        QVariantMap dash = m_dashboards.at(i).toMap();
        if (!dash.value(QStringLiteral("mode")).toString().isEmpty())
            continue;
        const QString mode = panelConfigMode(dashboardUrlPath(dash), m_panels);
        if (mode.isEmpty())
            continue;
        dash.insert(QStringLiteral("mode"), mode);
        m_dashboards[i] = dash;
        changed = true;
    }
    return changed;
}

QString LovelaceCoordinator::userId() const { return m_userId; }
bool LovelaceCoordinator::userIsAdmin() const { return m_userIsAdmin; }
QString LovelaceCoordinator::userName() const { return m_userName; }
QVariantList LovelaceCoordinator::areas() const { return m_areas; }
QVariantMap LovelaceCoordinator::energyPrefs() const { return m_energyPrefs; }
QString LovelaceCoordinator::pendingNavigate() const { return m_pendingNavigate; }
QString LovelaceCoordinator::pendingUrl() const { return m_pendingUrl; }
QString LovelaceCoordinator::pendingMoreInfo() const { return m_pendingMoreInfo; }
QString LovelaceCoordinator::pendingWebPath() const { return m_pendingWebPath; }
bool LovelaceCoordinator::pendingWebChromeless() const { return m_pendingWebChromeless; }
QString LovelaceCoordinator::ingressSession() const { return m_ingressSession; }
QVariantMap LovelaceCoordinator::pendingConfirmation() const { return m_pendingConfirmation; }
HassCameraStream *LovelaceCoordinator::cameraStream() const { return m_cameraStream; }

void LovelaceCoordinator::setCurrentUrlPath(const QString &path)
{
    // A web-to-native switch holds config loads until the open dashboard is known.
    if (m_startupHold)
        return;
    // An empty profile default is Overview. Do not load it before frontend
    // user data says that is actually the user's dashboard.
    if (!m_explicitDashboard && !m_defaultsReady)
        return;
    QString next = normalizeDashboardPath(path);
    const bool same = m_currentUrlPath == next;
    if (same && m_configId != 0 && m_configRequestPath == next)
        return;
    if (same && m_configId == 0 && pathConfigReady(next))
        return;
    m_configFallbackTried = true;
    m_pendingGenerated = false;
    m_currentUrlPath = next;
    if (!same)
        emit currentUrlPathChanged();
    if (m_viewsByPath.contains(next)) {
        if (m_configId != 0 && m_configRequestPath != next)
            m_configId = 0;
        m_currentConfig = m_configByPath.value(next);
        m_views = m_viewsByPath.value(next);
        if (m_currentViewIndex >= m_views.size())
            m_currentViewIndex = 0;
        m_configLoaded = true;
        rebuildConditionEntities();
        emit currentConfigChanged();
        emit viewsChanged();
        emit currentViewIndexChanged();
        emit currentViewChanged();
        if (m_statesLoaded)
            setReady(true);
        return;
    }
    if (m_wantRunning && m_socket && m_socket->authenticated())
        requestConfig();
}

void LovelaceCoordinator::pinDashboard(const QString &path)
{
    if (!m_explicitDashboard) {
        m_explicitDashboard = true;
        emit explicitDashboardChanged();
    }
    setCurrentUrlPath(path);
}

void LovelaceCoordinator::beginStartupHold()
{
    m_startupHold = true;
}

void LovelaceCoordinator::adoptStartupDashboard(const QString &path, bool explicitPath)
{
    m_startupHold = false;
    if (explicitPath) {
        if (!m_explicitDashboard) {
            m_explicitDashboard = true;
            emit explicitDashboardChanged();
        }
        // Leave the profile-default fetch running. explicitDashboard keeps
        // maybeRequestInitialConfig from replacing this path with Overview.
        setCurrentUrlPath(path);
        return;
    }
    // Ids are still zero when this runs before start(). Treating that as
    // "defaults arrived" would select Overview.
    if (!m_defaultsReady
            && m_frontendUserDataId == 0
            && m_frontendSystemDataId == 0)
        return;
    maybeRequestInitialConfig();
}

void LovelaceCoordinator::selectSwitcherPath(const QString &path)
{
    const QString next = normalizeDashboardPath(path);
    if (next == QLatin1String("media-browser")) {
        HelmsmanLog::info(QStringLiteral("ui"),
                          QStringLiteral("switcher native media-browser"));
        m_pendingNavigate = QStringLiteral("media-browser");
        emit pendingNavigateChanged();
        return;
    }
    if (isKnownDashboardPath(next)) {
        HelmsmanLog::info(QStringLiteral("ui"),
                          QStringLiteral("switcher native dashboard %1").arg(next));
        pinDashboard(next);
        return;
    }
    const QString component = panelComponentName(next, m_panels);
    // Ingress and iframe add-ons are not Lovelace. Probing lovelace/config
    // either fails or, worse, can return the default dashboard so the tap
    // looks like a no-op.
    if (!isLovelacePanelComponent(component)) {
        openPanelInWebView(next, component);
        return;
    }
    HelmsmanLog::info(QStringLiteral("ui"),
                      QStringLiteral("switcher probe lovelace %1").arg(next));
    requestPanelConfig(next);
}

bool LovelaceCoordinator::isKnownDashboardPath(const QString &path) const
{
    if (m_nativePanelPaths.contains(path))
        return true;
    for (int i = 0; i < m_dashboards.size(); ++i) {
        if (dashboardUrlPath(m_dashboards.at(i).toMap()) == path)
            return true;
    }
    return false;
}

void LovelaceCoordinator::requestPanelConfig(const QString &path)
{
    if (!m_socket || !m_socket->authenticated()) {
        openWebPath(path.isEmpty() ? QStringLiteral("/lovelace") : (QLatin1Char('/') + path));
        return;
    }
    m_pendingPanelPath = path;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("lovelace/config"));
    if (!path.isEmpty())
        msg.insert(QStringLiteral("url_path"), path);
    m_panelConfigId = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::applyProbedPanelConfig(const QString &path, bool success, const QVariant &result)
{
    if (success && configHasRenderableViews(result)) {
        m_nativePanelPaths.insert(path);
        QVariantMap map = configMapFromResult(result);
        if (map.isEmpty() && result.type() == QVariant::List)
            map.insert(QStringLiteral("views"), result.toList());
        m_configFallbackTried = true;
        m_pendingGenerated = false;
        if (m_currentUrlPath != path) {
            m_currentUrlPath = path;
            emit currentUrlPathChanged();
        }
        setError(QString());
        commitConfig(map);
        setBusy(false);
        return;
    }
    openWebPath(path.isEmpty() ? QStringLiteral("/lovelace") : (QLatin1Char('/') + path));
}

void LovelaceCoordinator::openPanelInWebView(const QString &path, const QString &component)
{
    const QVariantMap panel = panelByPath(path, m_panels);
    const QString iframeUrl = normalizeOpenedWebPath(iframeUrlFromPanel(panel));
    if (!iframeUrl.isEmpty()) {
        HelmsmanLog::info(QStringLiteral("ui"),
                          QStringLiteral("switcher iframe panel %1 (%2)")
                          .arg(iframeUrl, component));
        openWebPath(iframeUrl, true);
        return;
    }
    const QString slug = addonSlugFromPanel(panel, path);
    if (!slug.isEmpty()) {
        const QString fallback = path.isEmpty() ? QStringLiteral("/lovelace")
                                                : (QLatin1Char('/') + path);
        HelmsmanLog::info(QStringLiteral("ui"),
                          QStringLiteral("switcher ingress panel %1 (%2)")
                          .arg(slug, component));
        requestIngressOpen(slug, fallback);
        return;
    }
    const QString webPath = path.isEmpty() ? QStringLiteral("/lovelace")
                                           : (QLatin1Char('/') + path);
    HelmsmanLog::info(QStringLiteral("ui"),
                      QStringLiteral("switcher web panel %1 (%2)")
                      .arg(webPath, component));
    openWebPath(webPath);
}

void LovelaceCoordinator::requestIngressOpen(const QString &slug, const QString &fallbackPath)
{
    m_pendingIngressSlug = slug;
    m_pendingIngressFallback = fallbackPath;
    m_pendingIngressUrl.clear();
    if (!m_socket || !m_socket->authenticated()) {
        openWebPath(fallbackPath);
        return;
    }

    QJsonObject info;
    info.insert(QStringLiteral("type"), QStringLiteral("supervisor/api"));
    info.insert(QStringLiteral("endpoint"),
                QStringLiteral("/addons/%1/info").arg(slug));
    info.insert(QStringLiteral("method"), QStringLiteral("get"));
    m_ingressAddonInfoId = m_socket->sendCommand(info);
    if (m_ingressAddonInfoId == 0) {
        openWebPath(fallbackPath);
        return;
    }
    requestIngressSession();
}

void LovelaceCoordinator::requestIngressSession()
{
    if (!m_socket || !m_socket->authenticated() || m_ingressSessionId != 0)
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("supervisor/api"));
    msg.insert(QStringLiteral("endpoint"), QStringLiteral("/ingress/session"));
    msg.insert(QStringLiteral("method"), QStringLiteral("post"));
    m_ingressSessionId = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::setIngressSession(const QString &session)
{
    if (m_ingressSession == session)
        return;
    m_ingressSession = session;
    emit ingressSessionChanged();
}

void LovelaceCoordinator::finishIngressOpenIfReady()
{
    if (m_ingressAddonInfoId != 0 || m_ingressSessionId != 0)
        return;
    if (m_pendingIngressFallback.isEmpty() && m_pendingIngressUrl.isEmpty())
        return;
    const QString fallback = m_pendingIngressFallback;
    const QString ingressUrl = normalizeOpenedWebPath(m_pendingIngressUrl);
    m_pendingIngressSlug.clear();
    m_pendingIngressFallback.clear();
    m_pendingIngressUrl.clear();
    if (!ingressUrl.isEmpty() && !m_ingressSession.isEmpty()) {
        HelmsmanLog::info(QStringLiteral("ui"),
                          QStringLiteral("switcher ingress url %1").arg(ingressUrl));
        openWebPath(ingressUrl, true);
        return;
    }
    HelmsmanLog::info(QStringLiteral("ui"),
                      QStringLiteral("switcher ingress fallback %1").arg(fallback));
    openWebPath(fallback);
}

void LovelaceCoordinator::keepIngressSessionAlive()
{
    if (m_ingressSession.isEmpty() || m_ingressValidateId != 0)
        return;
    if (!m_socket || !m_socket->authenticated())
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("supervisor/api"));
    msg.insert(QStringLiteral("endpoint"), QStringLiteral("/ingress/validate_session"));
    msg.insert(QStringLiteral("method"), QStringLiteral("post"));
    QJsonObject data;
    data.insert(QStringLiteral("session"), m_ingressSession);
    msg.insert(QStringLiteral("data"), data);
    m_ingressValidateId = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::setCurrentViewIndex(int index)
{
    if (m_views.isEmpty()) {
        if (m_currentViewIndex != 0) {
            m_currentViewIndex = 0;
            emit currentViewIndexChanged();
            emit currentViewChanged();
        }
        return;
    }
    const int bounded = qBound(0, index, m_views.size() - 1);
    if (m_currentViewIndex == bounded)
        return;
    m_currentViewIndex = bounded;
    emit currentViewIndexChanged();
    emit currentViewChanged();
}

void LovelaceCoordinator::start()
{
    if (m_wantRunning)
        return;
    m_wantRunning = true;
    if (m_socket && m_socket->authenticated())
        subscribeAll();
}

void LovelaceCoordinator::stop()
{
    m_wantRunning = false;
    m_getStatesId = 0;
    m_subscribeStatesId = 0;
    m_subscribeLovelaceId = 0;
    m_subscribePanelsId = 0;
    m_subscribeRegistryId = 0;
    m_subscribeDevicesId = 0;
    m_dashboardsId = 0;
    m_entityRegistryId = 0;
    m_deviceRegistryId = 0;
    m_entityComponentIconsId = 0;
    m_entityIconsId = 0;
    m_panelsId = 0;
    m_panelConfigId = 0;
    m_ingressAddonInfoId = 0;
    m_ingressSessionId = 0;
    m_ingressValidateId = 0;
    m_pendingIngressSlug.clear();
    m_pendingIngressFallback.clear();
    m_pendingIngressUrl.clear();
    m_pendingPanelPath.clear();
    m_nativePanelPaths.clear();
    m_configId = 0;
    m_configRequestPath.clear();
    m_frontendUserDataId = 0;
    m_frontendSystemDataId = 0;
    // Keep the resolved default and any dashboard the user pinned. Clearing
    // them here made the next native open request Overview before frontend
    // user data came back.
    m_initialDashboardSelected = false;
    m_startupHold = false;
    // Command ids do not survive a reconnect, so in-flight media resolves have
    // to be forgotten or their pictures would never be requested again.
    m_mediaSourceById.clear();
    const QStringList abandonedOpens = m_mediaOpenById.values();
    m_mediaOpenById.clear();
    for (const QString &path : abandonedOpens)
        failMediaOpen(path);
    const QStringList abandonedDownloads = m_mediaDownloadById.values();
    m_mediaDownloadById.clear();
    for (const QString &path : abandonedDownloads)
        finishMediaDownload(path, QString());
    m_frigateStreamPathRequests.clear();
    const QStringList abandonedPending = m_mediaOpenPending.values();
    for (const QString &path : abandonedPending)
        failMediaOpen(path);
    m_mediaPending.clear();
    m_todoById.clear();
    m_todoRefreshById.clear();
    m_mediaBrowseById.clear();
    clearOptimisticPending();
    if (m_cameraStream)
        m_cameraStream->stop();
    setReady(false);
    // Keep entities and Lovelace config. Wi-Fi bounces used to call get_states
    // again and freeze the UI for 20s+ while parsing the full dump.
    m_configFallbackTried = false;
    m_pendingGenerated = false;
    m_generatedConfig = false;
    clearPendingConfirmation();
}

void LovelaceCoordinator::setLiveUpdates(bool live)
{
    if (m_liveUpdates == live)
        return;
    m_liveUpdates = live;
    if (!m_wantRunning || !m_socket || !m_socket->authenticated())
        return;
    if (live) {
        if (m_subscribeStatesId != 0)
            return;
        subscribeStates();
        requestStates();
    } else if (m_subscribeStatesId != 0) {
        QJsonObject msg;
        msg.insert(QStringLiteral("type"), QStringLiteral("unsubscribe_events"));
        msg.insert(QStringLiteral("subscription"), m_subscribeStatesId);
        m_socket->sendCommand(msg);
        m_subscribeStatesId = 0;
    }
}

void LovelaceCoordinator::clearForLogout()
{
    m_entities.clear();
    m_statesLoaded = false;
    m_configByPath.clear();
    m_viewsByPath.clear();
    m_views.clear();
    m_currentConfig.clear();
    m_configLoaded = false;
    m_currentUrlPath.clear();
    m_userDefaultPanel.clear();
    m_systemDefaultPanel.clear();
    m_initialDashboardSelected = false;
    m_startupHold = false;
    m_configRequestPath.clear();
    m_dashboards.clear();
    m_entityRegistry.clear();
    m_devices.clear();
    m_panels.clear();
    m_switcherItems.clear();
    m_frigateStreamPathRequests.clear();
    if (m_explicitDashboard) {
        m_explicitDashboard = false;
        emit explicitDashboardChanged();
    }
    if (m_defaultsReady) {
        m_defaultsReady = false;
        emit defaultsReadyChanged();
    }
    emit defaultUrlPathChanged();
    emit currentUrlPathChanged();
    emit dashboardsChanged();
    emit switcherItemsChanged();
    emit viewsChanged();
    emit currentConfigChanged();
}

void LovelaceCoordinator::refresh()
{
    m_statesLoaded = false;
    m_configLoaded = false;
    if (m_wantRunning && m_socket && m_socket->authenticated())
        subscribeAll();
}

void LovelaceCoordinator::selectViewByPath(const QString &path)
{
    for (int i = 0; i < m_views.size(); ++i) {
        const QVariantMap view = m_views.at(i).toMap();
        if (view.value(QStringLiteral("path")).toString() == path) {
            setCurrentViewIndex(i);
            return;
        }
    }
}

void LovelaceCoordinator::onConnectionReady()
{
    emit connectedChanged();
    setError(QString());
    const QString ingressSlug = m_pendingIngressSlug;
    const QString ingressFallback = m_pendingIngressFallback;
    m_ingressAddonInfoId = 0;
    m_ingressSessionId = 0;
    m_ingressValidateId = 0;
    if (m_wantRunning)
        subscribeAll();
    if (!ingressSlug.isEmpty())
        requestIngressOpen(ingressSlug, ingressFallback);
}

void LovelaceCoordinator::onConnectionFailed(const QString &message)
{
    emit connectedChanged();
    setBusy(false);
    setReady(false);
    if (!message.isEmpty())
        setError(message);
}

void LovelaceCoordinator::onAuthenticatedChanged()
{
    emit connectedChanged();
    if (!m_socket || !m_socket->authenticated())
        setReady(false);
}

void LovelaceCoordinator::subscribeAll()
{
    if (!m_socket || !m_socket->authenticated())
        return;
    const bool keepStates = m_statesLoaded && !m_entities.isEmpty();
    qWarning() << kClientName << "lovelace: subscribeAll path="
               << (m_currentUrlPath.isEmpty() ? QStringLiteral("(default)") : m_currentUrlPath)
               << "keepStates=" << keepStates;

    if (keepStates) {
        setBusy(false);
        requestDashboards();
        requestPanels();
        requestFrontendDefaults();
        // Re-fetch states quietly. Skipping get_states on reconnect left
        // person / device_tracker cards stuck on values missed while offline.
        // While live updates are off, turning them on fetches the states.
        if (m_liveUpdates)
            requestStates();
        // Under a startup hold the web path is not known yet. Loading now
        // would build Overview, including a card for every entity.
        if (!m_startupHold && (m_defaultsReady || m_explicitDashboard)) {
            if (pathConfigReady(m_currentUrlPath))
                setReady(true);
            else
                requestConfig();
        }
        const QStringList todoIds = m_todoItems.keys();
        for (int i = 0; i < todoIds.size(); ++i)
            fetchTodo(todoIds.at(i));
    } else {
        m_configLoaded = false;
        m_configFallbackTried = false;
        m_pendingGenerated = false;
        m_generatedConfig = false;
        setReady(false);
        setBusy(true);
        requestUser();
        requestStates();
        requestDashboards();
        requestPanels();
        requestFrontendDefaults();
        requestAreas();
        requestEntityRegistry();
        requestDeviceRegistry();
        requestEntityIcons();
        fetchEnergyPrefs();
    }

    m_subscribeStatesId = 0;
    if (m_liveUpdates)
        subscribeStates();

    QJsonObject subLovelace;
    subLovelace.insert(QStringLiteral("type"), QStringLiteral("subscribe_events"));
    subLovelace.insert(QStringLiteral("event_type"), QStringLiteral("lovelace_updated"));
    m_subscribeLovelaceId = m_socket->sendCommand(subLovelace);

    QJsonObject subPanels;
    subPanels.insert(QStringLiteral("type"), QStringLiteral("subscribe_events"));
    subPanels.insert(QStringLiteral("event_type"), QStringLiteral("panels_updated"));
    m_subscribePanelsId = m_socket->sendCommand(subPanels);

    QJsonObject subRegistry;
    subRegistry.insert(QStringLiteral("type"), QStringLiteral("subscribe_events"));
    subRegistry.insert(QStringLiteral("event_type"), QStringLiteral("entity_registry_updated"));
    m_subscribeRegistryId = m_socket->sendCommand(subRegistry);

    QJsonObject subDevices;
    subDevices.insert(QStringLiteral("type"), QStringLiteral("subscribe_events"));
    subDevices.insert(QStringLiteral("event_type"), QStringLiteral("device_registry_updated"));
    m_subscribeDevicesId = m_socket->sendCommand(subDevices);
}

void LovelaceCoordinator::subscribeStates()
{
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("subscribe_events"));
    msg.insert(QStringLiteral("event_type"), QStringLiteral("state_changed"));
    m_subscribeStatesId = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::requestDashboards()
{
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("lovelace/dashboards/list"));
    m_dashboardsId = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::requestPanels()
{
    if (!m_socket || !m_socket->authenticated())
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("get_panels"));
    m_panelsId = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::requestConfig()
{
    if (!m_socket || !m_socket->authenticated())
        return;
    if (m_startupHold)
        return;
    setError(QString());
    if (m_viewsByPath.isEmpty())
        setReady(false);
    m_configLoaded = false;
    m_pendingGenerated = false;
    m_generatedConfig = false;
    setBusy(true);
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("lovelace/config"));
    m_configRequestPath = m_currentUrlPath;
    if (!m_currentUrlPath.isEmpty())
        msg.insert(QStringLiteral("url_path"), m_currentUrlPath);
    m_configId = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::requestStates()
{
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("get_states"));
    m_getStatesId = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::requestUser()
{
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("auth/current_user"));
    m_userIdReq = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::requestFrontendDefaults()
{
    if (m_initialDashboardSelected)
        return;

    QJsonObject user;
    user.insert(QStringLiteral("type"), QStringLiteral("frontend/get_user_data"));
    user.insert(QStringLiteral("key"), QStringLiteral("core"));
    m_frontendUserDataId = m_socket->sendCommand(user);

    QJsonObject system;
    system.insert(QStringLiteral("type"), QStringLiteral("frontend/get_system_data"));
    system.insert(QStringLiteral("key"), QStringLiteral("core"));
    m_frontendSystemDataId = m_socket->sendCommand(system);
}

void LovelaceCoordinator::maybeRequestInitialConfig()
{
    if (m_dashboardsId != 0 || m_frontendUserDataId != 0
            || m_frontendSystemDataId != 0)
        return;
    // Remember that the default panel is known even if a web path is still
    // being read. The hold below only skips the config request.
    if (!m_defaultsReady) {
        m_defaultsReady = true;
        emit defaultsReadyChanged();
    }
    if (m_startupHold)
        return;

    if (!m_initialDashboardSelected) {
        // A pinned dashboard (switcher or the page open in the web UI) wins
        // over the profile default. Otherwise wait until that default is known
        // so an empty path does not load Overview.
        if (!m_explicitDashboard) {
            const QString path = defaultUrlPath();
            if (m_currentUrlPath != path) {
                m_currentUrlPath = path;
                emit currentUrlPathChanged();
            }
        }
        m_initialDashboardSelected = true;
    }

    if (m_wantRunning && m_socket && m_socket->authenticated()
            && m_configId == 0 && !pathConfigReady(m_currentUrlPath))
        requestConfig();
}

void LovelaceCoordinator::requestAreas()
{
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("config/area_registry/list"));
    m_areasId = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::requestEntityRegistry()
{
    if (!m_socket || !m_socket->authenticated())
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("config/entity_registry/list"));
    m_entityRegistryId = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::requestDeviceRegistry()
{
    if (!m_socket || !m_socket->authenticated())
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("config/device_registry/list"));
    m_deviceRegistryId = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::requestEntityIcons()
{
    if (!m_socket || !m_socket->authenticated())
        return;
    QJsonObject component;
    component.insert(QStringLiteral("type"), QStringLiteral("frontend/get_icons"));
    component.insert(QStringLiteral("category"), QStringLiteral("entity_component"));
    m_entityComponentIconsId = m_socket->sendCommand(component);

    QJsonObject entity;
    entity.insert(QStringLiteral("type"), QStringLiteral("frontend/get_icons"));
    entity.insert(QStringLiteral("category"), QStringLiteral("entity"));
    m_entityIconsId = m_socket->sendCommand(entity);
}

void LovelaceCoordinator::fetchEnergyPrefs()
{
    if (!m_socket || !m_socket->authenticated())
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("energy/get_prefs"));
    m_energyId = m_socket->sendCommand(msg);
}

void LovelaceCoordinator::onResultReceived(int id, bool success, const QVariant &result, const QVariantMap &error)
{
    if (id == 0)
        return;

    if (m_frigateStreamPathRequests.contains(id)) {
        const QString key = m_frigateStreamPathRequests.take(id);
        const QString path = result.toMap().value(QStringLiteral("path")).toString();
        if (!success || path.isEmpty()) {
            const QString message = error.value(QStringLiteral("message")).toString();
            qWarning() << kClientName << "lovelace: could not sign Frigate stream path"
                       << key << message;
            emit frigateStreamPathFailed(key, message.isEmpty()
                                         ? QStringLiteral("Home Assistant returned no signed path.")
                                         : message);
        } else {
            emit frigateStreamPathReady(key, path);
        }
        return;
    }

    if (m_templateKeys.contains(id)) {
        const QString key = m_templateKeys.take(id);
        if (success) {
            const QString value = result.toString();
            m_templates.insert(key, value);
            emit templateReady(key, value);
        }
        return;
    }
    if (m_todoById.contains(id)) {
        const QString entityId = m_todoById.take(id);
        if (success) {
            m_todoItems.insert(entityId, todoItemListOf(result));
            emit todoReady(entityId);
        } else {
            qWarning() << kClientName << "lovelace: todo list failed" << entityId << error;
        }
        return;
    }
    if (m_todoRefreshById.contains(id)) {
        const QString entityId = m_todoRefreshById.take(id);
        if (success)
            fetchTodo(entityId);
        return;
    }
    if (m_mediaBrowseById.contains(id)) {
        const MediaBrowseRequest req = m_mediaBrowseById.take(id);
        if (success) {
            emit mediaBrowseReady(req.entityId, req.mediaContentId, result.toMap());
        } else {
            const QString message = error.value(QStringLiteral("message")).toString();
            qWarning() << kClientName << "lovelace: browse_media failed"
                       << req.entityId << message;
            emit mediaBrowseFailed(req.entityId, req.mediaContentId, message);
        }
        return;
    }
    if (m_mediaOpenById.contains(id)) {
        const QString path = m_mediaOpenById.take(id);
        if (!success) {
            qWarning() << "Helmsman lovelace: cannot open media source" << path
                       << error.value(QStringLiteral("message")).toString();
            emit mediaOpenReady(path, QString(), QString());
            return;
        }
        const QVariantMap map = result.toMap();
        const QString url = map.value(QStringLiteral("url")).toString();
        const QString mime = map.value(QStringLiteral("mime_type")).toString();
        if (url.isEmpty()) {
            qWarning() << "Helmsman lovelace: open media source returned empty URL" << path;
            failMediaOpen(path);
            return;
        }
        const QString absolute = resolveMedia(url);
        const QString mimeLower = mime.toLower();
        if (looksLikeImageMedia(path, mimeLower)) {
            // Download with auth into the media cache, then hand QML a file://.
            m_mediaOpenPending.insert(path);
            if (m_mediaCache.contains(path)) {
                m_mediaOpenPending.remove(path);
                emit mediaOpenReady(path, m_mediaCache.value(path), mime);
                return;
            }
            if (m_mediaPending.contains(path))
                return;
            m_mediaPending.insert(path);
            getMedia(QUrl(absolute), path);
            return;
        }
        if (!QDesktopServices::openUrl(QUrl(absolute)))
            qWarning() << "Helmsman lovelace: system open failed for" << absolute;
        // Let the browser page clear its busy state even when the system handler owns playback.
        emit mediaOpenReady(path, absolute, mime);
        return;
    }
    if (m_mediaSourceById.contains(id)) {
        const QString path = m_mediaSourceById.take(id);
        // The resolved URL is signed and short-lived, so the cache stays keyed
        // on the media-source reference the cards already know.
        const QString url = success
                ? result.toMap().value(QStringLiteral("url")).toString()
                : QString();
        if (url.isEmpty()) {
            qWarning() << "Helmsman lovelace: cannot resolve media source" << path
                       << error.value(QStringLiteral("message")).toString();
            m_mediaPending.remove(path);
            failMediaOpen(path);
            return;
        }
        getMedia(QUrl(resolveMedia(url)), path);
        return;
    }
    if (m_mediaDownloadById.contains(id)) {
        const QString path = m_mediaDownloadById.take(id);
        const QString url = success
                ? result.toMap().value(QStringLiteral("url")).toString()
                : QString();
        if (url.isEmpty()) {
            qWarning() << "Helmsman lovelace: cannot resolve media for download" << path
                       << error.value(QStringLiteral("message")).toString();
            finishMediaDownload(path, QString());
            return;
        }
        getMedia(QUrl(resolveMedia(url)), path, 0, QStringLiteral("mediaDownload"));
        return;
    }
    if (id == m_frontendUserDataId) {
        m_frontendUserDataId = 0;
        if (success && takeFrontendDefaultPanel(result, &m_userDefaultPanel))
            emit defaultUrlPathChanged();
        maybeRequestInitialConfig();
        return;
    }
    if (id == m_frontendSystemDataId) {
        m_frontendSystemDataId = 0;
        if (success && takeFrontendDefaultPanel(result, &m_systemDefaultPanel))
            emit defaultUrlPathChanged();
        maybeRequestInitialConfig();
        return;
    }

    if (id == m_getStatesId) {
        m_getStatesId = 0;
        if (success)
            applyStates(result);
        else
            setError(error.value(QStringLiteral("message")).toString());
        return;
    }
    if (id == m_dashboardsId) {
        m_dashboardsId = 0;
        if (success)
            applyDashboards(result);
        else
            applyDashboards(QVariantList());
        maybeRequestInitialConfig();
        return;
    }
    if (id == m_panelsId) {
        m_panelsId = 0;
        if (success)
            applyPanels(result);
        else
            applyPanels(QVariantMap());
        return;
    }
    if (id == m_panelConfigId) {
        m_panelConfigId = 0;
        const QString path = m_pendingPanelPath;
        m_pendingPanelPath.clear();
        applyProbedPanelConfig(path, success, result);
        return;
    }
    if (id == m_ingressAddonInfoId) {
        m_ingressAddonInfoId = 0;
        if (success)
            m_pendingIngressUrl = supervisorDataString(result, QStringLiteral("ingress_url"));
        else
            m_pendingIngressUrl.clear();
        if (m_pendingIngressUrl.isEmpty()) {
            HelmsmanLog::info(QStringLiteral("ui"),
                              QStringLiteral("switcher ingress info failed for %1")
                              .arg(m_pendingIngressSlug));
        }
        finishIngressOpenIfReady();
        return;
    }
    if (id == m_ingressSessionId) {
        m_ingressSessionId = 0;
        const QString session = success
                ? supervisorDataString(result, QStringLiteral("session"))
                : QString();
        if (!session.isEmpty())
            setIngressSession(session);
        else
            HelmsmanLog::info(QStringLiteral("ui"),
                              QStringLiteral("switcher ingress session failed"));
        finishIngressOpenIfReady();
        return;
    }
    if (id == m_ingressValidateId) {
        m_ingressValidateId = 0;
        if (success)
            return;
        HelmsmanLog::info(QStringLiteral("ui"),
                          QStringLiteral("ingress session expired; creating another"));
        requestIngressSession();
        return;
    }
    if (id == m_configId) {
        m_configId = 0;
        // The path can move while this reply is in flight (web selection
        // arriving after a default fetch). Drop the stale body.
        if (m_configRequestPath != m_currentUrlPath) {
            if (m_wantRunning && !m_startupHold && m_socket && m_socket->authenticated()
                    && !pathConfigReady(m_currentUrlPath))
                requestConfig();
            return;
        }
        if (success)
            applyConfig(result);
        else
            handleConfigFailure(error);
        return;
    }
    if (id == m_userIdReq) {
        m_userIdReq = 0;
        if (success)
            applyUser(result);
        return;
    }
    if (id == m_areasId) {
        m_areasId = 0;
        if (success)
            applyAreas(result);
        if (m_generatedConfig || m_pendingGenerated)
            applyGeneratedConfig();
        return;
    }
    if (id == m_entityRegistryId) {
        m_entityRegistryId = 0;
        if (success)
            applyEntityRegistry(result);
        if (m_generatedConfig || m_pendingGenerated)
            applyGeneratedConfig();
        return;
    }
    if (id == m_deviceRegistryId) {
        m_deviceRegistryId = 0;
        if (success)
            applyDeviceRegistry(result);
        if (m_generatedConfig || m_pendingGenerated)
            applyGeneratedConfig();
        return;
    }
    if (id == m_entityComponentIconsId) {
        m_entityComponentIconsId = 0;
        if (success)
            applyIconResources(QStringLiteral("entity_component"), result);
        return;
    }
    if (id == m_entityIconsId) {
        m_entityIconsId = 0;
        if (success)
            applyIconResources(QStringLiteral("entity"), result);
        return;
    }
    if (id == m_energyId) {
        m_energyId = 0;
        if (success) {
            m_energyPrefs = result.toMap();
            emit energyPrefsChanged();
        }
        return;
    }
    if (m_serviceCommandEntities.contains(id)) {
        finishServiceCommand(id, success);
        return;
    }
}

void LovelaceCoordinator::onEventReceived(int id, const QVariantMap &event)
{
    if (id == m_subscribeStatesId) {
        applyStateChanged(event);
        return;
    }
    if (id == m_subscribeLovelaceId) {
        const QVariantMap data = event.value(QStringLiteral("data")).toMap();
        const QString path = data.value(QStringLiteral("url_path")).toString();
        if (path.isEmpty() || path == m_currentUrlPath
                || (path == QLatin1String("lovelace") && m_currentUrlPath.isEmpty()))
            requestConfig();
        requestDashboards();
        return;
    }
    if (id == m_subscribePanelsId) {
        requestPanels();
        return;
    }
    if (id == m_subscribeRegistryId) {
        requestEntityRegistry();
        return;
    }
    if (id == m_subscribeDevicesId) {
        requestDeviceRegistry();
        return;
    }
    if (m_templateKeys.contains(id)) {
        const QString key = m_templateKeys.value(id);
        QString value = event.value(QStringLiteral("result")).toString();
        if (value.isEmpty())
            value = event.value(QStringLiteral("value")).toString();
        m_templates.insert(key, value);
        emit templateReady(key, value);
    }
}

void LovelaceCoordinator::applyStates(const QVariant &result)
{
    const QVariantList list = variantListOf(result);
    // Soft merge after reconnect: emit per-entity changes only. A full clear
    // + statesRevision bump rebuilt every card and froze the UI for seconds.
    if (m_statesLoaded && !m_entities.isEmpty()) {
        applyStatesMerge(list);
        return;
    }
    m_entities.clear();
    for (int i = 0; i < list.size(); ++i)
        applyStateObject(list.at(i).toMap());
    reconcilePendingStates();
    m_statesLoaded = true;
    ++m_statesRevision;
    emit statesRevisionChanged();
    if (m_pendingGenerated)
        applyGeneratedConfig();
    else if (m_configLoaded)
        setReady(true);
}

void LovelaceCoordinator::applyStatesMerge(const QVariantList &list)
{
    QHash<QString, bool> seen;
    seen.reserve(list.size());
    bool anyChange = false;
    bool pendingTouched = false;
    for (int i = 0; i < list.size(); ++i) {
        const QVariantMap state = list.at(i).toMap();
        const QString entityId = state.value(QStringLiteral("entity_id")).toString();
        if (entityId.isEmpty())
            continue;
        seen.insert(entityId, true);
        const QVariantMap previous = m_entities.value(entityId);
        if (previous == state)
            continue;
        m_entities.insert(entityId, state);
        anyChange = true;
        if (m_conditionEntities.contains(entityId))
            pendingTouched = true;
        if (m_optimisticPending.contains(entityId)) {
            pendingTouched = true;
            if (pendingMatches(entityId, state))
                m_optimisticPending.remove(entityId);
            else
                overlayPending(entityId);
            if (m_optimisticPending.isEmpty())
                m_pendingTimer.stop();
        }
        emit entityChanged(entityId);
    }
    // Drop entities that disappeared while we were offline.
    const QStringList existing = m_entities.keys();
    for (int i = 0; i < existing.size(); ++i) {
        const QString entityId = existing.at(i);
        if (seen.contains(entityId))
            continue;
        m_entities.remove(entityId);
        anyChange = true;
        if (m_conditionEntities.contains(entityId))
            pendingTouched = true;
        emit entityChanged(entityId);
    }
    reconcilePendingStates();
    m_statesLoaded = true;
    if (anyChange && (pendingTouched || m_needsBroadStateBump)) {
        ++m_statesRevision;
        emit statesRevisionChanged();
    }
}

void LovelaceCoordinator::applyStateObject(const QVariantMap &state)
{
    const QString entityId = state.value(QStringLiteral("entity_id")).toString();
    if (entityId.isEmpty())
        return;
    m_entities.insert(entityId, state);
}

void LovelaceCoordinator::applyStateChanged(const QVariantMap &event)
{
    const QVariantMap data = event.value(QStringLiteral("data")).toMap();
    const QString entityId = data.value(QStringLiteral("entity_id")).toString();
    const QVariantMap newState = data.value(QStringLiteral("new_state")).toMap();
    if (entityId.isEmpty())
        return;
    if (newState.isEmpty())
        m_entities.remove(entityId);
    else
        m_entities.insert(entityId, newState);
    bool pendingTouched = false;
    if (m_optimisticPending.contains(entityId)) {
        pendingTouched = true;
        if (newState.isEmpty() || pendingMatches(entityId, newState))
            m_optimisticPending.remove(entityId);
        else
            overlayPending(entityId);
        if (m_optimisticPending.isEmpty())
            m_pendingTimer.stop();
    }
    emit entityChanged(entityId);
    // Avoid rebinding every card on each HA state tick. Cards listen to
    // entityChanged for their own entity; statesRevision is for visibility /
    // filters / pending overlays that affect layout across the tree.
    if (pendingTouched
            || m_needsBroadStateBump
            || m_conditionEntities.contains(entityId)) {
        ++m_statesRevision;
        emit statesRevisionChanged();
    }
}

void LovelaceCoordinator::applyDashboards(const QVariant &result)
{
    const QVariantList list = variantListOf(result);
    QVariantMap overview;
    overview.insert(QStringLiteral("id"), QStringLiteral("lovelace"));
    overview.insert(QStringLiteral("url_path"), QString());
    overview.insert(QStringLiteral("title"), QStringLiteral("Overview"));
    overview.insert(QStringLiteral("icon"), QStringLiteral("mdi:view-dashboard"));
    QVariantList withDefault;
    withDefault.append(overview);
    for (int i = 0; i < list.size(); ++i) {
        QVariantMap dash = list.at(i).toMap();
        dash.insert(QStringLiteral("url_path"), dashboardUrlPath(dash));
        if (dash.value(QStringLiteral("title")).toString().isEmpty()) {
            const QString path = dash.value(QStringLiteral("url_path")).toString();
            dash.insert(QStringLiteral("title"), path.isEmpty() ? QStringLiteral("Overview") : path);
        }
        withDefault.append(dash);
    }
    m_dashboards = withDefault;
    stampDashboardModes();
    emit dashboardsChanged();
    rebuildSwitcherItems();
}

void LovelaceCoordinator::applyPanels(const QVariant &result)
{
    m_panels = result.toMap();
    if (stampDashboardModes())
        emit dashboardsChanged();
    rebuildSwitcherItems();
}

void LovelaceCoordinator::rebuildSwitcherItems()
{
    QVariantList items;
    QSet<QString> seen;

    for (int i = 0; i < m_dashboards.size(); ++i) {
        QVariantMap dash = m_dashboards.at(i).toMap();
        dash.insert(QStringLiteral("kind"), QStringLiteral("lovelace"));
        items.append(dash);
        seen.insert(dashboardUrlPath(dash));
    }

    // Same sidebar entry Home Assistant shows for the Media panel.
    if (!seen.contains(QStringLiteral("media-browser"))) {
        QVariantMap media;
        media.insert(QStringLiteral("url_path"), QStringLiteral("media-browser"));
        media.insert(QStringLiteral("title"),
                     HelmsmanI18n::instance()
                     ? HelmsmanI18n::instance()->translation(QStringLiteral("media_browser"))
                     : QStringLiteral("Media browser"));
        media.insert(QStringLiteral("icon"), QStringLiteral("mdi:play-box-multiple"));
        media.insert(QStringLiteral("kind"), QStringLiteral("media-browser"));
        items.append(media);
        seen.insert(QStringLiteral("media-browser"));
    }

    QVariantList webItems;
    QVariantMap::const_iterator it = m_panels.constBegin();
    for (; it != m_panels.constEnd(); ++it) {
        const QVariantMap panel = it.value().toMap();
        const QString component = panel.value(QStringLiteral("component_name")).toString();
        const QString path = panelUrlPath(it.key(), panel);
        if (path.isEmpty() || isBuiltInPanelPath(path) || seen.contains(path))
            continue;
        if (!panelShowsInSidebar(panel))
            continue;

        const QString title = panel.value(QStringLiteral("title")).toString();
        if (title.isEmpty())
            continue;

        QString icon = panel.value(QStringLiteral("icon")).toString();
        if (icon.isEmpty())
            icon = (component == QLatin1String("lovelace"))
                    ? QStringLiteral("mdi:view-dashboard")
                    : QStringLiteral("mdi:puzzle");

        QVariantMap item;
        item.insert(QStringLiteral("url_path"), path);
        item.insert(QStringLiteral("title"), title);
        item.insert(QStringLiteral("icon"), icon);
        item.insert(QStringLiteral("kind"),
                    component == QLatin1String("lovelace")
                    ? QStringLiteral("lovelace")
                    : QStringLiteral("panel"));
        webItems.append(item);
        seen.insert(path);
    }
    std::sort(webItems.begin(), webItems.end(), [](const QVariant &left, const QVariant &right) {
        return left.toMap().value(QStringLiteral("title")).toString()
                .localeAwareCompare(right.toMap().value(QStringLiteral("title")).toString()) < 0;
    });
    items += webItems;

    if (m_switcherItems == items)
        return;
    m_switcherItems = items;
    emit switcherItemsChanged();
}

void LovelaceCoordinator::applyConfig(const QVariant &result)
{
    QVariantMap map = configMapFromResult(result);
    if (map.isEmpty() && result.type() == QVariant::List) {
        map.insert(QStringLiteral("views"), result.toList());
    }
    map = expandLovelaceStrategies(map);
    const QVariantList views = variantListOf(map.value(QStringLiteral("views")));
    // Unexpanded / unknown strategies (areas, home, …) still fall back to the
    // generated overview. Map strategy is expanded above into a panel map.
    if (map.isEmpty() || (map.contains(QStringLiteral("strategy")) && views.isEmpty())) {
        applyGeneratedConfig();
        return;
    }
    setError(QString());
    commitConfig(map);
    setBusy(false);
}

void LovelaceCoordinator::commitConfig(const QVariantMap &config)
{
    m_currentConfig = expandLovelaceStrategies(config);
    m_views = normalizeViews(m_currentConfig);
    if (m_currentViewIndex >= m_views.size())
        m_currentViewIndex = 0;
    m_configLoaded = true;
    m_pendingGenerated = false;
    m_generatedConfig = false;
    m_configByPath.insert(m_currentUrlPath, m_currentConfig);
    m_viewsByPath.insert(m_currentUrlPath, m_views);
    rebuildConditionEntities();
    ++m_configsRevision;
    emit currentConfigChanged();
    emit viewsChanged();
    emit currentViewChanged();
    emit configsRevisionChanged();
    if (m_statesLoaded)
        setReady(true);
}

void LovelaceCoordinator::handleConfigFailure(const QVariantMap &error)
{
    qWarning() << kClientName << "lovelace/config failed for"
               << (m_currentUrlPath.isEmpty() ? QStringLiteral("(default)") : m_currentUrlPath)
               << error;
    if (isConfigNotFound(error)) {
        if (tryFallbackDashboard())
            return;
        applyGeneratedConfig();
        return;
    }
    setBusy(false);
    setError(error.value(QStringLiteral("message")).toString());
}

bool LovelaceCoordinator::tryFallbackDashboard()
{
    if (m_configFallbackTried)
        return false;
    m_configFallbackTried = true;
    QString next;
    for (int i = 0; i < m_dashboards.size(); ++i) {
        const QString path = dashboardUrlPath(m_dashboards.at(i).toMap());
        if (!path.isEmpty()) {
            next = path;
            break;
        }
    }
    if (next.isEmpty() || next == m_currentUrlPath)
        return false;
    m_currentUrlPath = next;
    emit currentUrlPathChanged();
    requestConfig();
    return true;
}

void LovelaceCoordinator::applyGeneratedConfig()
{
    if (!m_statesLoaded) {
        m_pendingGenerated = true;
        setBusy(true);
        return;
    }
    m_pendingGenerated = false;

    QVariantList cards;
    QSet<QString> placed;

    // Prefer HA's room layout when areas are available (matches the default
    // Overview / home strategy the web UI shows new users).
    if (!m_areas.isEmpty() && !m_entityRegistry.isEmpty()) {
        QList<QPair<QString, QString> > areaOrder;
        for (int i = 0; i < m_areas.size(); ++i) {
            const QVariantMap area = m_areas.at(i).toMap();
            const QString areaId = area.value(QStringLiteral("area_id")).toString().isEmpty()
                    ? area.value(QStringLiteral("id")).toString()
                    : area.value(QStringLiteral("area_id")).toString();
            if (areaId.isEmpty())
                continue;
            const QString name = area.value(QStringLiteral("name")).toString();
            areaOrder.append(qMakePair(areaId, name.isEmpty() ? areaId : name));
        }
        std::sort(areaOrder.begin(), areaOrder.end(),
                  [](const QPair<QString, QString> &a, const QPair<QString, QString> &b) {
            return a.second.localeAwareCompare(b.second) < 0;
        });

        for (int i = 0; i < areaOrder.size(); ++i) {
            const QString areaId = areaOrder.at(i).first;
            QVariantList entities = areaEntities(areaId);
            QStringList ids;
            for (int e = 0; e < entities.size(); ++e) {
                const QString entityId = entities.at(e).toString();
                const QString domain = domainOfEntity(entityId);
                if (domain.isEmpty() || skipGeneratedDomain(domain))
                    continue;
                if (placed.contains(entityId))
                    continue;
                ids.append(entityId);
            }
            if (ids.isEmpty())
                continue;
            std::sort(ids.begin(), ids.end());
            QVariantMap heading;
            heading.insert(QStringLiteral("type"), QStringLiteral("heading"));
            heading.insert(QStringLiteral("heading"), areaOrder.at(i).second);
            cards.append(heading);
            for (int e = 0; e < ids.size(); ++e) {
                placed.insert(ids.at(e));
                QVariantMap tile;
                tile.insert(QStringLiteral("type"), QStringLiteral("tile"));
                tile.insert(QStringLiteral("entity"), ids.at(e));
                cards.append(tile);
            }
        }
    }

    QHash<QString, QStringList> byDomain;
    QHash<QString, QVariantMap>::const_iterator it = m_entities.constBegin();
    for (; it != m_entities.constEnd(); ++it) {
        const QString entityId = it.key();
        if (placed.contains(entityId))
            continue;
        const QString domain = domainOfEntity(entityId);
        if (domain.isEmpty() || skipGeneratedDomain(domain))
            continue;
        byDomain[domain].append(entityId);
    }

    QStringList remaining = byDomain.keys();
    const QStringList order = generatedDomainOrder();
    for (int i = 0; i < order.size(); ++i) {
        const QString domain = order.at(i);
        QStringList ids = byDomain.take(domain);
        remaining.removeAll(domain);
        if (ids.isEmpty())
            continue;
        std::sort(ids.begin(), ids.end());
        QVariantMap heading;
        heading.insert(QStringLiteral("type"), QStringLiteral("heading"));
        heading.insert(QStringLiteral("heading"),
                       placed.isEmpty() ? headingForDomain(domain)
                                        : (QStringLiteral("Other · ") + headingForDomain(domain)));
        cards.append(heading);
        for (int e = 0; e < ids.size(); ++e) {
            QVariantMap tile;
            tile.insert(QStringLiteral("type"), QStringLiteral("tile"));
            tile.insert(QStringLiteral("entity"), ids.at(e));
            cards.append(tile);
        }
    }
    remaining.sort();
    for (int i = 0; i < remaining.size(); ++i) {
        const QString domain = remaining.at(i);
        QStringList ids = byDomain.value(domain);
        if (ids.isEmpty())
            continue;
        std::sort(ids.begin(), ids.end());
        QVariantMap heading;
        heading.insert(QStringLiteral("type"), QStringLiteral("heading"));
        heading.insert(QStringLiteral("heading"),
                       placed.isEmpty() ? headingForDomain(domain)
                                        : (QStringLiteral("Other · ") + headingForDomain(domain)));
        cards.append(heading);
        for (int e = 0; e < ids.size(); ++e) {
            QVariantMap tile;
            tile.insert(QStringLiteral("type"), QStringLiteral("tile"));
            tile.insert(QStringLiteral("entity"), ids.at(e));
            cards.append(tile);
        }
    }

    if (cards.isEmpty()) {
        QVariantMap heading;
        heading.insert(QStringLiteral("type"), QStringLiteral("heading"));
        heading.insert(QStringLiteral("heading"), QStringLiteral("No entities yet"));
        cards.append(heading);
    }

    QVariantMap section;
    section.insert(QStringLiteral("cards"), cards);
    QVariantMap view;
    view.insert(QStringLiteral("title"), QStringLiteral("Home"));
    view.insert(QStringLiteral("path"), QStringLiteral("home"));
    view.insert(QStringLiteral("type"), QStringLiteral("sections"));
    view.insert(QStringLiteral("sections"), QVariantList() << section);
    QVariantMap config;
    config.insert(QStringLiteral("views"), QVariantList() << view);

    setError(QString());
    commitConfig(config);
    m_generatedConfig = true;
    setBusy(false);
}

void LovelaceCoordinator::applyUser(const QVariant &result)
{
    const QVariantMap user = result.toMap();
    m_userId = user.value(QStringLiteral("id")).toString();
    m_userName = user.value(QStringLiteral("name")).toString();
    m_userIsAdmin = user.value(QStringLiteral("is_admin")).toBool();
    emit userIdChanged();
}

void LovelaceCoordinator::applyAreas(const QVariant &result)
{
    m_areas = variantListOf(result);
    emit areasChanged();
}

void LovelaceCoordinator::bumpStatesRevision()
{
    ++m_statesRevision;
    emit statesRevisionChanged();
}

void LovelaceCoordinator::collectEntitiesFromConditions(const QVariant &conditions)
{
    const QVariantList list = variantListOf(conditions);
    for (int i = 0; i < list.size(); ++i) {
        const QVariant &item = list.at(i);
        if (item.type() == QVariant::String) {
            const QString entityId = item.toString();
            if (!entityId.isEmpty())
                m_conditionEntities.insert(entityId);
            continue;
        }
        const QVariantMap cond = item.toMap();
        if (cond.isEmpty())
            continue;
        const QString entityId = conditionEntityId(cond);
        if (!entityId.isEmpty())
            m_conditionEntities.insert(entityId);
        if (cond.contains(QStringLiteral("conditions")))
            collectEntitiesFromConditions(cond.value(QStringLiteral("conditions")));
    }
}

void LovelaceCoordinator::collectConditionEntities(const QVariant &value)
{
    if (value.type() == QVariant::List) {
        const QVariantList list = value.toList();
        for (int i = 0; i < list.size(); ++i)
            collectConditionEntities(list.at(i));
        return;
    }
    if (value.type() != QVariant::Map)
        return;
    const QVariantMap map = value.toMap();
    const QString type = map.value(QStringLiteral("type")).toString();
    if (type == QLatin1String("entity-filter"))
        m_needsBroadStateBump = true;
    if (map.contains(QStringLiteral("visibility"))) {
        collectEntitiesFromConditions(map.value(QStringLiteral("visibility")));
        const QString owner = map.value(QStringLiteral("entity")).toString();
        if (!owner.isEmpty())
            m_conditionEntities.insert(owner);
    }
    if (type == QLatin1String("conditional")
            || map.contains(QStringLiteral("conditions")))
        collectEntitiesFromConditions(map.value(QStringLiteral("conditions")));
    if (map.contains(QStringLiteral("state_filter"))
            && type == QLatin1String("entity-filter"))
        m_needsBroadStateBump = true;
    if (map.contains(QStringLiteral("badges")))
        collectConditionEntities(map.value(QStringLiteral("badges")));
    if (map.contains(QStringLiteral("cards")))
        collectConditionEntities(map.value(QStringLiteral("cards")));
    if (map.contains(QStringLiteral("card")))
        collectConditionEntities(map.value(QStringLiteral("card")));
    if (map.contains(QStringLiteral("sections")))
        collectConditionEntities(map.value(QStringLiteral("sections")));
    if (map.contains(QStringLiteral("elements")))
        collectConditionEntities(map.value(QStringLiteral("elements")));
}

void LovelaceCoordinator::rebuildConditionEntities()
{
    m_conditionEntities.clear();
    m_needsBroadStateBump = false;
    QHash<QString, QVariantList>::const_iterator it = m_viewsByPath.constBegin();
    for (; it != m_viewsByPath.constEnd(); ++it)
        collectConditionEntities(it.value());
    collectConditionEntities(m_views);
}

void LovelaceCoordinator::applyEntityRegistry(const QVariant &result)
{
    m_entityRegistry.clear();
    const QVariantList list = variantListOf(result);
    for (int i = 0; i < list.size(); ++i) {
        const QVariantMap entry = list.at(i).toMap();
        const QString entityId = entry.value(QStringLiteral("entity_id")).toString();
        if (!entityId.isEmpty())
            m_entityRegistry.insert(entityId, entry);
    }
    bumpStatesRevision();
}

void LovelaceCoordinator::applyDeviceRegistry(const QVariant &result)
{
    m_devices.clear();
    const QVariantList list = variantListOf(result);
    for (int i = 0; i < list.size(); ++i) {
        const QVariantMap entry = list.at(i).toMap();
        const QString id = entry.value(QStringLiteral("id")).toString();
        if (!id.isEmpty())
            m_devices.insert(id, entry);
    }
    bumpStatesRevision();
}

QString LovelaceCoordinator::deviceName(const QString &deviceId) const
{
    if (deviceId.isEmpty())
        return QString();
    const QVariantMap device = m_devices.value(deviceId);
    const QString byUser = device.value(QStringLiteral("name_by_user")).toString();
    if (!byUser.isEmpty())
        return byUser;
    return device.value(QStringLiteral("name")).toString();
}

void LovelaceCoordinator::applyIconResources(const QString &category, const QVariant &result)
{
    const QVariantMap root = result.toMap();
    const QVariantMap resources = root.contains(QStringLiteral("resources"))
            ? root.value(QStringLiteral("resources")).toMap()
            : root;
    if (category == QLatin1String("entity_component"))
        m_entityComponentIcons = resources;
    else
        m_entityIcons = resources;
    bumpStatesRevision();
}

QString LovelaceCoordinator::iconFromComponentResources(const QString &domain,
                                                         const QString &deviceClass,
                                                         const QString &state) const
{
    const QVariantMap domainMap = m_entityComponentIcons.value(domain).toMap();
    if (domainMap.isEmpty())
        return QString();
    if (!deviceClass.isEmpty()) {
        const QString specific = iconEntryDefault(domainMap.value(deviceClass).toMap(), state);
        if (!specific.isEmpty())
            return specific;
    }
    QString fallback = iconEntryDefault(domainMap.value(QStringLiteral("_")).toMap(), state);
    if (fallback.isEmpty())
        fallback = iconEntryDefault(domainMap, state);
    return fallback;
}

QString LovelaceCoordinator::iconFromEntityResources(const QString &platform,
                                                      const QString &translationKey,
                                                      const QString &state) const
{
    if (platform.isEmpty() || translationKey.isEmpty())
        return QString();
    const QVariantMap integration = m_entityIcons.value(platform).toMap();
    if (integration.isEmpty())
        return QString();
    return iconEntryDefault(integration.value(translationKey).toMap(), state);
}

QString LovelaceCoordinator::resolvedEntityIcon(const QString &entityId) const
{
    const QVariantMap state = m_entities.value(entityId);
    const QVariantMap attrs = state.value(QStringLiteral("attributes")).toMap();
    const QVariantMap registry = m_entityRegistry.value(entityId);
    const QString domain = domainOfEntity(entityId);
    const QString current = state.value(QStringLiteral("state")).toString();
    QString deviceClass = attrs.value(QStringLiteral("device_class")).toString();
    if (deviceClass.isEmpty())
        deviceClass = registry.value(QStringLiteral("device_class")).toString();
    if (deviceClass.isEmpty())
        deviceClass = registry.value(QStringLiteral("original_device_class")).toString();

    const QString registryIcon = registry.value(QStringLiteral("icon")).toString();
    if (!registryIcon.isEmpty())
        return registryIcon;

    const QString attrIcon = attrs.value(QStringLiteral("icon")).toString();
    if (!attrIcon.isEmpty())
        return attrIcon;

    const QString originalIcon = registry.value(QStringLiteral("original_icon")).toString();
    if (!originalIcon.isEmpty())
        return originalIcon;

    const QString translated = iconFromEntityResources(
                registry.value(QStringLiteral("platform")).toString(),
                registry.value(QStringLiteral("translation_key")).toString(),
                current);
    if (!translated.isEmpty())
        return translated;

    const QString component = iconFromComponentResources(domain, deviceClass, current);
    if (!component.isEmpty())
        return component;

    return defaultIconForDomain(domain);
}

QVariantList LovelaceCoordinator::normalizeViews(const QVariantMap &config) const
{
    QVariantList views = variantListOf(config.value(QStringLiteral("views")));
    QVariantList out;
    for (int i = 0; i < views.size(); ++i) {
        QVariantMap view = views.at(i).toMap();
        QString type = view.value(QStringLiteral("type")).toString();
        // Keep custom roots (e.g. custom:horizontal-layout) as-is; QML picks a
        // layout from word hints and always falls back to masonry.
        if (type.isEmpty())
            type = view.contains(QStringLiteral("sections"))
                    ? QStringLiteral("sections")
                    : QStringLiteral("masonry");
        view.insert(QStringLiteral("type"), type);
        if (view.value(QStringLiteral("path")).toString().isEmpty())
            view.insert(QStringLiteral("path"), QString::number(i));

        QVariantList sections = variantListOf(view.value(QStringLiteral("sections")));
        QVariantList decoratedSections;
        for (int s = 0; s < sections.size(); ++s) {
            QVariantMap section = sections.at(s).toMap();
            QVariantList cards = decorateCards(variantListOf(section.value(QStringLiteral("cards"))));
            const QString title = section.value(QStringLiteral("title")).toString();
            if (!title.isEmpty()) {
                QVariantMap heading;
                heading.insert(QStringLiteral("type"), QStringLiteral("heading"));
                heading.insert(QStringLiteral("heading"), title);
                const QString icon = section.value(QStringLiteral("icon")).toString();
                if (!icon.isEmpty())
                    heading.insert(QStringLiteral("icon"), icon);
                heading.insert(QStringLiteral("_columns"), 12);
                heading.insert(QStringLiteral("_rows"), 1);
                cards.prepend(heading);
            }
            section.insert(QStringLiteral("cards"), cards);
            decoratedSections.append(section);
        }
        view.insert(QStringLiteral("sections"), decoratedSections);
        view.insert(QStringLiteral("cards"), decorateCards(variantListOf(view.value(QStringLiteral("cards")))));
        out.append(view);
    }
    return out;
}

QVariantMap LovelaceCoordinator::decorateCard(const QVariantMap &card) const
{
    QVariantMap out = card;
    out.insert(QStringLiteral("_columns"), gridColumnsOf(card));
    out.insert(QStringLiteral("_rows"), gridRowsOf(card));
    const QString type = card.value(QStringLiteral("type")).toString();
    if (type == QLatin1String("picture-elements") || type == QLatin1String("picture")) {
        const QString title = card.value(QStringLiteral("title")).toString().trimmed();
        if (!title.isEmpty())
            out.insert(QStringLiteral("_helmsman_card_title"), title);
    }
    // Built-in stacks/grids, plus layout-card roots (custom:horizontal-layout,
    // custom:vertical-layout, …) and any other container that ships a cards[].
    if (card.contains(QStringLiteral("cards"))) {
        if (type == QLatin1String("grid")) {
            // HA grid is CSS repeat(N, 1fr): every child occupies one cell.
            // Type defaults such as button/tile = 6 are for the sections 12-col
            // layout, not for nested grid packing (those produced 2+1 rows).
            const bool square = !card.contains(QStringLiteral("square"))
                    || card.value(QStringLiteral("square")).toBool();
            const QVariantList inner = variantListOf(card.value(QStringLiteral("cards")));
            QVariantList decorated;
            decorated.reserve(inner.size());
            for (const QVariant &entry : inner) {
                QVariantMap child = decorateCard(entry.toMap());
                child.insert(QStringLiteral("_columns"), 1);
                if (square) {
                    child.insert(QStringLiteral("_square"), true);
                    if (child.value(QStringLiteral("_rows")).toInt() <= 0)
                        child.insert(QStringLiteral("_rows"), 1);
                }
                decorated.append(child);
            }
            out.insert(QStringLiteral("cards"), decorated);
        } else {
            out.insert(QStringLiteral("cards"),
                       decorateCards(variantListOf(card.value(QStringLiteral("cards")))));
        }
    }
    // conditional, auto-entities, and similar wrappers ship one nested card.
    if (card.contains(QStringLiteral("card"))) {
        const QVariantMap nested = card.value(QStringLiteral("card")).toMap();
        if (!nested.isEmpty())
            out.insert(QStringLiteral("card"), decorateCard(nested));
    }
    return out;
}

QVariantList LovelaceCoordinator::decorateCards(const QVariantList &cards) const
{
    QVariantList out;
    for (int i = 0; i < cards.size(); ++i)
        out.append(decorateCard(cards.at(i).toMap()));
    return out;
}

QVariantMap LovelaceCoordinator::entity(const QString &entityId) const
{
    return m_entities.value(entityId);
}

QString LovelaceCoordinator::entityState(const QString &entityId) const
{
    return m_entities.value(entityId).value(QStringLiteral("state")).toString();
}

QString LovelaceCoordinator::entityOnlyName(const QString &entityId) const
{
    const QVariantMap registry = m_entityRegistry.value(entityId);
    QString name = registry.value(QStringLiteral("name")).toString();
    if (name.isEmpty())
        name = registry.value(QStringLiteral("original_name")).toString();
    if (name.isEmpty()) {
        name = m_entities.value(entityId).value(QStringLiteral("attributes")).toMap()
                .value(QStringLiteral("friendly_name")).toString();
    }
    if (!name.isEmpty())
        return name;
    return objectIdOf(entityId);
}

QString LovelaceCoordinator::deviceIdFor(const QString &entityId) const
{
    return m_entityRegistry.value(entityId).value(QStringLiteral("device_id")).toString();
}

QVariantMap LovelaceCoordinator::entityRecord(const QString &entityId) const
{
    return m_entityRegistry.value(entityId);
}

QString LovelaceCoordinator::nameFromConfig(const QString &entityId, const QVariant &nameConfig) const
{
    if (nameConfig.type() == QVariant::String || nameConfig.type() == QVariant::ByteArray) {
        const QString text = nameConfig.toString();
        if (!text.isEmpty())
            return text;
    }
    if (nameConfig.type() == QVariant::Map || nameConfig.userType() == QMetaType::QVariantMap) {
        const QVariantMap map = nameConfig.toMap();
        const QString type = map.value(QStringLiteral("type")).toString();
        if (type == QLatin1String("text"))
            return map.value(QStringLiteral("text")).toString();
        if (type == QLatin1String("entity"))
            return entityOnlyName(entityId);
        if (type == QLatin1String("device"))
            return deviceName(deviceIdFor(entityId));
        if (type == QLatin1String("area")) {
            QString areaId = m_entityRegistry.value(entityId).value(QStringLiteral("area_id")).toString();
            if (areaId.isEmpty())
                areaId = m_devices.value(deviceIdFor(entityId)).value(QStringLiteral("area_id")).toString();
            return areaName(areaId);
        }
        const QString text = map.value(QStringLiteral("text")).toString();
        if (!text.isEmpty())
            return text;
    }
    if (nameConfig.type() == QVariant::List) {
        const QVariantList parts = nameConfig.toList();
        QStringList words;
        for (int i = 0; i < parts.size(); ++i) {
            const QString word = nameFromConfig(entityId, parts.at(i));
            if (!word.isEmpty())
                words.append(word);
        }
        return words.join(QLatin1Char(' '));
    }
    return QString();
}

QString LovelaceCoordinator::configuredName(const QString &entityId, const QVariant &nameConfig) const
{
    const QString configured = nameFromConfig(entityId, nameConfig);
    if (!configured.isEmpty())
        return configured;
    return friendlyName(entityId);
}

QString LovelaceCoordinator::friendlyName(const QString &entityId, const QString &fallback) const
{
    const QString entityName = entityOnlyName(entityId);
    const bool named = !entityName.isEmpty() && entityName != objectIdOf(entityId);
    if (!named && !fallback.isEmpty() && m_entityRegistry.value(entityId).isEmpty()
            && m_entities.value(entityId).isEmpty())
        return fallback;
    // An entity assigned to an area directly drops the device prefix, matching HA.
    const QVariantMap registry = m_entityRegistry.value(entityId);
    const bool ownArea = !registry.value(QStringLiteral("area_id")).toString().isEmpty();
    const QString devName = deviceName(deviceIdFor(entityId));
    QString composed = entityName;
    if (!ownArea && !devName.isEmpty() && !entityName.isEmpty()
            && entityName != devName
            && !entityName.startsWith(devName + QLatin1Char(' ')))
        composed = devName + QLatin1Char(' ') + entityName;
    if (!composed.isEmpty())
        return composed;
    if (!fallback.isEmpty())
        return fallback;
    return entityId;
}

QString LovelaceCoordinator::entityIcon(const QString &entityId, const QString &fallback) const
{
    if (!fallback.isEmpty())
        return fallback;
    return resolvedEntityIcon(entityId);
}

QString LovelaceCoordinator::domainOf(const QString &entityId) const
{
    return domainOfEntity(entityId);
}

bool LovelaceCoordinator::isOn(const QString &entityId) const
{
    const QString domain = domainOfEntity(entityId);
    const QString state = entityState(entityId);
    if (state == QLatin1String("unavailable") || state == QLatin1String("unknown"))
        return false;
    if (domain == QLatin1String("cover"))
        return state == QLatin1String("open") || state == QLatin1String("opening");
    if (domain == QLatin1String("lock"))
        return state == QLatin1String("unlocked");
    if (domain == QLatin1String("climate") || domain == QLatin1String("water_heater")
            || domain == QLatin1String("humidifier"))
        return state != QLatin1String("off");
    if (domain == QLatin1String("alarm_control_panel"))
        return state != QLatin1String("disarmed");
    if (domain == QLatin1String("media_player"))
        return state != QLatin1String("off") && state != QLatin1String("idle")
                && state != QLatin1String("standby");
    return state == QLatin1String("on") || state == QLatin1String("home")
            || state == QLatin1String("active") || state == QLatin1String("playing");
}

bool LovelaceCoordinator::isPending(const QString &entityId) const
{
    return !entityId.isEmpty() && m_optimisticPending.contains(entityId);
}

bool LovelaceCoordinator::isToggleable(const QString &entityId) const
{
    return domainIsToggleable(domainOfEntity(entityId));
}

bool LovelaceCoordinator::isAvailable(const QString &entityId) const
{
    const QString state = entityState(entityId);
    return state != QLatin1String("unavailable") && state != QLatin1String("unknown")
            && !state.isEmpty();
}

bool LovelaceCoordinator::isEntityHidden(const QString &entityId) const
{
    if (entityId.isEmpty())
        return false;
    return registryHidden(m_entityRegistry.value(entityId));
}

bool LovelaceCoordinator::isEntityDisabled(const QString &entityId) const
{
    if (entityId.isEmpty())
        return false;
    return registryDisabled(m_entityRegistry.value(entityId));
}

bool LovelaceCoordinator::entityDimmed(const QString &entityId) const
{
    if (entityId.isEmpty())
        return false;
    return isEntityDisabled(entityId) || !isAvailable(entityId);
}

bool LovelaceCoordinator::entityEntryVisible(const QVariant &entry) const
{
    if (entry.type() == QVariant::String)
        return !isEntityHidden(entry.toString());

    const QVariantMap map = entry.toMap();
    if (map.isEmpty())
        return true;

    const QString type = map.value(QStringLiteral("type")).toString();
    if (type == QLatin1String("conditional")) {
        if (!isVisible(map.value(QStringLiteral("conditions"))))
            return false;
        const QVariant row = map.value(QStringLiteral("row"));
        if (row.isValid() && !row.isNull())
            return entityEntryVisible(row);
        return true;
    }

    if (map.contains(QStringLiteral("visibility"))
            && !evalConditions(variantListOf(map.value(QStringLiteral("visibility"))), true,
                               map.value(QStringLiteral("entity")).toString()))
        return false;

    // Entity rows may carry conditions without wrapping as type: conditional.
    if ((type.isEmpty() || type == QLatin1String("entity"))
            && map.contains(QStringLiteral("conditions"))
            && !isVisible(map.value(QStringLiteral("conditions"))))
        return false;

    const QString entityId = map.value(QStringLiteral("entity")).toString();
    if (!entityId.isEmpty() && isEntityHidden(entityId))
        return false;
    return true;
}

QVariant LovelaceCoordinator::attribute(const QString &entityId, const QString &key) const
{
    return m_entities.value(entityId).value(QStringLiteral("attributes")).toMap().value(key);
}

QString LovelaceCoordinator::entityDeviceClass(const QString &entityId) const
{
    const QVariantMap attrs = m_entities.value(entityId)
            .value(QStringLiteral("attributes")).toMap();
    const QVariantMap registry = m_entityRegistry.value(entityId);
    QString deviceClass = attrs.value(QStringLiteral("device_class")).toString();
    if (deviceClass.isEmpty())
        deviceClass = registry.value(QStringLiteral("device_class")).toString();
    if (deviceClass.isEmpty())
        deviceClass = registry.value(QStringLiteral("original_device_class")).toString();
    return deviceClass;
}

QString LovelaceCoordinator::binarySensorStateLabel(const QString &deviceClass,
                                                    bool on) const
{
    HelmsmanI18n *i18n = HelmsmanI18n::instance();
    // Match Home Assistant binary_sensor device_class on/off meanings.
    // Keep each translation() call as a plain QStringLiteral so check-i18n
    // can see the key.
    if (deviceClass == QLatin1String("door")
            || deviceClass == QLatin1String("garage_door")
            || deviceClass == QLatin1String("opening")
            || deviceClass == QLatin1String("window")) {
        if (on)
            return i18n->translation(QStringLiteral("state_open"));
        return i18n->translation(QStringLiteral("state_closed"));
    }
    if (deviceClass == QLatin1String("lock")) {
        if (on)
            return i18n->translation(QStringLiteral("state_unlocked"));
        return i18n->translation(QStringLiteral("state_locked"));
    }
    if (deviceClass == QLatin1String("moisture")) {
        if (on)
            return i18n->translation(QStringLiteral("state_wet"));
        return i18n->translation(QStringLiteral("state_dry"));
    }
    if (deviceClass == QLatin1String("motion")
            || deviceClass == QLatin1String("gas")
            || deviceClass == QLatin1String("smoke")
            || deviceClass == QLatin1String("carbon_monoxide")
            || deviceClass == QLatin1String("sound")
            || deviceClass == QLatin1String("vibration")
            || deviceClass == QLatin1String("tamper")
            || deviceClass == QLatin1String("power")) {
        if (on)
            return i18n->translation(QStringLiteral("state_detected"));
        return i18n->translation(QStringLiteral("state_clear"));
    }
    if (deviceClass == QLatin1String("occupancy")) {
        if (on)
            return i18n->translation(QStringLiteral("state_occupied"));
        return i18n->translation(QStringLiteral("state_clear"));
    }
    if (deviceClass == QLatin1String("presence")) {
        if (on)
            return i18n->translation(QStringLiteral("state_home"));
        return i18n->translation(QStringLiteral("state_away"));
    }
    if (deviceClass == QLatin1String("connectivity")) {
        if (on)
            return i18n->translation(QStringLiteral("state_connected"));
        return i18n->translation(QStringLiteral("state_disconnected"));
    }
    if (deviceClass == QLatin1String("plug")) {
        if (on)
            return i18n->translation(QStringLiteral("state_plugged_in"));
        return i18n->translation(QStringLiteral("state_unplugged"));
    }
    if (deviceClass == QLatin1String("battery")) {
        if (on)
            return i18n->translation(QStringLiteral("state_low"));
        return i18n->translation(QStringLiteral("state_normal"));
    }
    if (deviceClass == QLatin1String("battery_charging")) {
        if (on)
            return i18n->translation(QStringLiteral("state_charging"));
        return i18n->translation(QStringLiteral("state_not_charging"));
    }
    if (deviceClass == QLatin1String("cold")) {
        if (on)
            return i18n->translation(QStringLiteral("state_cold"));
        return i18n->translation(QStringLiteral("state_normal"));
    }
    if (deviceClass == QLatin1String("heat")) {
        if (on)
            return i18n->translation(QStringLiteral("state_hot"));
        return i18n->translation(QStringLiteral("state_normal"));
    }
    if (deviceClass == QLatin1String("light")) {
        if (on)
            return i18n->translation(QStringLiteral("state_light_detected"));
        return i18n->translation(QStringLiteral("state_no_light"));
    }
    if (deviceClass == QLatin1String("problem")) {
        if (on)
            return i18n->translation(QStringLiteral("state_problem"));
        return i18n->translation(QStringLiteral("state_ok"));
    }
    if (deviceClass == QLatin1String("running")) {
        if (on)
            return i18n->translation(QStringLiteral("state_running"));
        return i18n->translation(QStringLiteral("state_not_running"));
    }
    if (deviceClass == QLatin1String("safety")) {
        if (on)
            return i18n->translation(QStringLiteral("state_unsafe"));
        return i18n->translation(QStringLiteral("state_safe"));
    }
    if (deviceClass == QLatin1String("moving")) {
        if (on)
            return i18n->translation(QStringLiteral("state_moving"));
        return i18n->translation(QStringLiteral("state_not_moving"));
    }
    if (deviceClass == QLatin1String("update")) {
        if (on)
            return i18n->translation(QStringLiteral("state_update_available"));
        return i18n->translation(QStringLiteral("state_up_to_date"));
    }
    return QString();
}

QString LovelaceCoordinator::namedStateLabel(const QString &state) const
{
    HelmsmanI18n *i18n = HelmsmanI18n::instance();
    if (state == QLatin1String("open"))
        return i18n->translation(QStringLiteral("state_open"));
    if (state == QLatin1String("closed"))
        return i18n->translation(QStringLiteral("state_closed"));
    if (state == QLatin1String("opening"))
        return i18n->translation(QStringLiteral("state_opening"));
    if (state == QLatin1String("closing"))
        return i18n->translation(QStringLiteral("state_closing"));
    if (state == QLatin1String("locked"))
        return i18n->translation(QStringLiteral("state_locked"));
    if (state == QLatin1String("unlocked"))
        return i18n->translation(QStringLiteral("state_unlocked"));
    if (state == QLatin1String("locking"))
        return i18n->translation(QStringLiteral("state_locking"));
    if (state == QLatin1String("unlocking"))
        return i18n->translation(QStringLiteral("state_unlocking"));
    if (state == QLatin1String("jammed"))
        return i18n->translation(QStringLiteral("state_jammed"));
    if (state == QLatin1String("stopped"))
        return i18n->translation(QStringLiteral("state_stopped"));
    if (state == QLatin1String("on"))
        return i18n->translation(QStringLiteral("on"));
    if (state == QLatin1String("off"))
        return i18n->translation(QStringLiteral("off"));
    if (state == QLatin1String("home"))
        return i18n->translation(QStringLiteral("state_home"));
    if (state == QLatin1String("not_home") || state == QLatin1String("away"))
        return i18n->translation(QStringLiteral("state_away"));
    return QString();
}

QString LovelaceCoordinator::formatStateValue(const QString &entityId,
                                              const QString &state) const
{
    HelmsmanI18n *i18n = HelmsmanI18n::instance();
    if (state == QLatin1String("unavailable"))
        return i18n->translation(QStringLiteral("unavailable"));
    if (state == QLatin1String("unknown") || state.isEmpty())
        return i18n->translation(QStringLiteral("unknown"));

    const QString domain = domainOfEntity(entityId);
    if (domain == QLatin1String("script")) {
        if (state == QLatin1String("on"))
            return i18n->translation(QStringLiteral("running"));
        return i18n->translation(QStringLiteral("run"));
    }

    if (domain == QLatin1String("binary_sensor")
            && (state == QLatin1String("on") || state == QLatin1String("off"))) {
        const QString label = binarySensorStateLabel(entityDeviceClass(entityId),
                                                     state == QLatin1String("on"));
        if (!label.isEmpty())
            return label;
    }

    const QString named = namedStateLabel(state);
    if (!named.isEmpty())
        return named;

    QString pretty = state;
    pretty.replace(QLatin1Char('_'), QLatin1Char(' '));
    if (!pretty.isEmpty())
        pretty[0] = pretty[0].toUpper();
    return pretty;
}

QString LovelaceCoordinator::formatState(const QString &entityId) const
{
    const QVariantMap st = m_entities.value(entityId);
    const QString state = st.value(QStringLiteral("state")).toString();
    const QVariantMap attrs = st.value(QStringLiteral("attributes")).toMap();
    const QString unit = attrs.value(QStringLiteral("unit_of_measurement")).toString();
    if (!unit.isEmpty()
            && state != QLatin1String("unavailable")
            && state != QLatin1String("unknown")
            && !state.isEmpty())
        return state + QLatin1Char(' ') + unit;
    return formatStateValue(entityId, state);
}

QString LovelaceCoordinator::areaName(const QString &areaId) const
{
    for (int i = 0; i < m_areas.size(); ++i) {
        const QVariantMap area = m_areas.at(i).toMap();
        if (area.value(QStringLiteral("area_id")).toString() == areaId
                || area.value(QStringLiteral("id")).toString() == areaId)
            return area.value(QStringLiteral("name")).toString();
    }
    return areaId;
}

QVariantList LovelaceCoordinator::areaEntities(const QString &areaId) const
{
    QVariantList out;
    if (areaId.isEmpty())
        return out;
    QHash<QString, QVariantMap>::const_iterator it = m_entityRegistry.constBegin();
    for (; it != m_entityRegistry.constEnd(); ++it) {
        if (registryDisabled(it.value()) || registryHidden(it.value()))
            continue;
        if (!m_entities.contains(it.key()))
            continue;
        QString area = it.value().value(QStringLiteral("area_id")).toString();
        if (area.isEmpty()) {
            const QString deviceId = it.value().value(QStringLiteral("device_id")).toString();
            area = m_devices.value(deviceId).value(QStringLiteral("area_id")).toString();
        }
        if (area == areaId)
            out.append(it.key());
    }
    return out;
}

QVariantList LovelaceCoordinator::relatedEntities(const QString &entityId) const
{
    QVariantList out;
    if (entityId.isEmpty())
        return out;

    const QString deviceId = m_entityRegistry.value(entityId)
            .value(QStringLiteral("device_id")).toString();
    const QString objectId = objectIdOf(entityId);
    const QString objectPrefix = objectId.isEmpty()
            ? QString() : (objectId + QLatin1Char('_'));
    QStringList ids;

    if (!deviceId.isEmpty()) {
        QHash<QString, QVariantMap>::const_iterator it = m_entityRegistry.constBegin();
        for (; it != m_entityRegistry.constEnd(); ++it) {
            const QString id = it.key();
            if (id == entityId)
                continue;
            const QVariantMap entry = it.value();
            if (entry.value(QStringLiteral("device_id")).toString() != deviceId)
                continue;
            if (registryDisabled(entry) || !m_entities.contains(id))
                continue;
            ids.append(id);
        }
    } else if (!objectPrefix.isEmpty()) {
        QHash<QString, QVariantMap>::const_iterator it = m_entities.constBegin();
        for (; it != m_entities.constEnd(); ++it) {
            const QString id = it.key();
            if (id == entityId)
                continue;
            if (!objectIdOf(id).startsWith(objectPrefix))
                continue;
            if (registryDisabled(m_entityRegistry.value(id)))
                continue;
            ids.append(id);
        }
    }

    std::sort(ids.begin(), ids.end(), [this](const QString &a, const QString &b) {
        const int rankA = relatedRank(domainOfEntity(a));
        const int rankB = relatedRank(domainOfEntity(b));
        if (rankA != rankB)
            return rankA < rankB;
        return friendlyName(a).localeAwareCompare(friendlyName(b)) < 0;
    });

    for (int i = 0; i < ids.size(); ++i)
        out.append(ids.at(i));
    return out;
}

QVariantList LovelaceCoordinator::zones() const
{
    QVariantList out;
    QHash<QString, QVariantMap>::const_iterator it = m_entities.constBegin();
    for (; it != m_entities.constEnd(); ++it) {
        if (it.key().startsWith(QLatin1String("zone.")))
            out.append(it.value());
    }
    return out;
}

namespace {

bool attributeIsNumber(const QVariant &value)
{
    if (!value.isValid() || value.isNull())
        return false;
    bool ok = false;
    value.toDouble(&ok);
    return ok;
}

// Mirrors Home Assistant getEntityLocation: lat/lon attributes, or a person
// resolved through the first active in_zones entry.
bool entityHasMapLocation(const QVariantMap &stateObj,
                          const QHash<QString, QVariantMap> &states)
{
    const QVariantMap attrs = stateObj.value(QStringLiteral("attributes")).toMap();
    if (attributeIsNumber(attrs.value(QStringLiteral("latitude")))
            && attributeIsNumber(attrs.value(QStringLiteral("longitude"))))
        return true;

    const QString entityId = stateObj.value(QStringLiteral("entity_id")).toString();
    if (domainOfEntity(entityId) != QLatin1String("person"))
        return false;

    const QVariantList inZones = attrs.value(QStringLiteral("in_zones")).toList();
    for (int i = 0; i < inZones.size(); ++i) {
        const QString zoneId = inZones.at(i).toString();
        if (zoneId.isEmpty())
            continue;
        const QVariantMap zone = states.value(zoneId);
        if (zone.isEmpty())
            continue;
        const QVariantMap zoneAttrs = zone.value(QStringLiteral("attributes")).toMap();
        if (zoneAttrs.value(QStringLiteral("passive")).toBool())
            continue;
        if (attributeIsNumber(zoneAttrs.value(QStringLiteral("latitude")))
                && attributeIsNumber(zoneAttrs.value(QStringLiteral("longitude"))))
            return true;
    }
    return false;
}

QString configEntityId(const QVariant &entry)
{
    if (entry.type() == QVariant::String)
        return entry.toString();
    return entry.toMap().value(QStringLiteral("entity")).toString();
}

QStringList allLocatedEntityIds(const QHash<QString, QVariantMap> &states,
                                const QHash<QString, QVariantMap> &registry)
{
    QSet<QString> personSources;
    QStringList located;
    QHash<QString, QVariantMap>::const_iterator it = states.constBegin();
    for (; it != states.constEnd(); ++it) {
        const QString entityId = it.key();
        const QVariantMap stateObj = it.value();
        if (!entityHasMapLocation(stateObj, states))
            continue;
        located.append(entityId);
        if (domainOfEntity(entityId) == QLatin1String("person")) {
            const QString source = stateObj.value(QStringLiteral("attributes")).toMap()
                    .value(QStringLiteral("source")).toString();
            if (!source.isEmpty())
                personSources.insert(source);
        }
    }

    QStringList out;
    out.reserve(located.size());
    for (int i = 0; i < located.size(); ++i) {
        const QString entityId = located.at(i);
        if (personSources.contains(entityId))
            continue;
        if (registryHidden(registry.value(entityId)))
            continue;
        out.append(entityId);
    }
    return out;
}

QStringList geoLocationEntityIds(const QHash<QString, QVariantMap> &states,
                                 const QVariantList &sources)
{
    if (sources.isEmpty())
        return QStringList();

    bool includeAll = false;
    QSet<QString> sourceNames;
    for (int i = 0; i < sources.size(); ++i) {
        const QVariant entry = sources.at(i);
        QString name;
        if (entry.type() == QVariant::String)
            name = entry.toString();
        else
            name = entry.toMap().value(QStringLiteral("source")).toString();
        if (name == QLatin1String("all")) {
            includeAll = true;
            break;
        }
        if (!name.isEmpty())
            sourceNames.insert(name);
    }

    QStringList out;
    QHash<QString, QVariantMap>::const_iterator it = states.constBegin();
    for (; it != states.constEnd(); ++it) {
        const QString entityId = it.key();
        if (domainOfEntity(entityId) != QLatin1String("geo_location"))
            continue;
        if (includeAll) {
            out.append(entityId);
            continue;
        }
        const QString source = it.value().value(QStringLiteral("attributes")).toMap()
                .value(QStringLiteral("source")).toString();
        if (sourceNames.contains(source))
            out.append(entityId);
    }
    return out;
}

} // namespace

QVariantList LovelaceCoordinator::mapCardEntities(const QVariantMap &card) const
{
    QVariantList out;
    QSet<QString> seen;

    const auto appendId = [&](const QString &entityId) {
        if (entityId.isEmpty() || seen.contains(entityId))
            return;
        seen.insert(entityId);
        out.append(entityId);
    };

    if (card.value(QStringLiteral("show_all")).toBool()) {
        const QStringList located = allLocatedEntityIds(m_entities, m_entityRegistry);
        for (int i = 0; i < located.size(); ++i)
            appendId(located.at(i));
        return out;
    }

    const QVariantList entities = card.value(QStringLiteral("entities")).toList();
    for (int i = 0; i < entities.size(); ++i)
        appendId(configEntityId(entities.at(i)));

    const QVariantList geoSources = card.value(QStringLiteral("geo_location_sources")).toList();
    const QStringList geoIds = geoLocationEntityIds(m_entities, geoSources);
    for (int i = 0; i < geoIds.size(); ++i)
        appendId(geoIds.at(i));

    return out;
}

bool LovelaceCoordinator::isVisible(const QVariant &visibility) const
{
    const QVariantList conditions = variantListOf(visibility);
    if (conditions.isEmpty())
        return true;
    return evalConditions(conditions, true);
}

bool LovelaceCoordinator::cardVisible(const QVariantMap &card) const
{
    if (card.contains(QStringLiteral("visibility"))
            && !evalConditions(variantListOf(card.value(QStringLiteral("visibility"))), true,
                               card.value(QStringLiteral("entity")).toString()))
        return false;
    const QString type = card.value(QStringLiteral("type")).toString();
    if (type == QLatin1String("conditional")
            && !evalConditions(variantListOf(card.value(QStringLiteral("conditions"))), true))
        return false;
    const QString entityId = card.value(QStringLiteral("entity")).toString();
    if (!entityId.isEmpty() && isEntityHidden(entityId))
        return false;
    return true;
}

bool LovelaceCoordinator::evalConditions(const QVariantList &conditions, bool matchAll,
                                         const QString &ownerEntityId) const
{
    if (conditions.isEmpty())
        return true;
    bool any = false;
    for (int i = 0; i < conditions.size(); ++i) {
        QVariantMap condition = conditions.at(i).toMap();
        if (condition.isEmpty() && conditions.at(i).type() == QVariant::String) {
            condition.insert(QStringLiteral("entity"), conditions.at(i).toString());
            condition.insert(QStringLiteral("state"), QStringLiteral("on"));
        }
        const bool ok = evalCondition(condition, ownerEntityId);
        if (matchAll && !ok)
            return false;
        if (!matchAll && ok)
            return true;
        any = any || ok;
    }
    return matchAll ? true : any;
}

bool LovelaceCoordinator::evalCondition(const QVariantMap &condition,
                                        const QString &ownerEntityId) const
{
    QString type = condition.value(QStringLiteral("condition")).toString();
    if (type.isEmpty())
        type = condition.value(QStringLiteral("type")).toString();

    if (type == QLatin1String("and"))
        return evalConditions(variantListOf(condition.value(QStringLiteral("conditions"))), true,
                              ownerEntityId);
    if (type == QLatin1String("or"))
        return evalConditions(variantListOf(condition.value(QStringLiteral("conditions"))), false,
                              ownerEntityId);
    if (type == QLatin1String("not"))
        return !evalConditions(variantListOf(condition.value(QStringLiteral("conditions"))), true,
                               ownerEntityId);

    if (type == QLatin1String("user")) {
        const QStringList users = stringListOf(condition.value(QStringLiteral("users")));
        return users.isEmpty() || users.contains(m_userId);
    }

    if (type == QLatin1String("screen"))
        return mediaQueryMatches(condition.value(QStringLiteral("media_query")).toString());

    if (type == QLatin1String("numeric_state")) {
        QString entityId = conditionEntityId(condition);
        if (entityId.isEmpty())
            entityId = ownerEntityId;
        bool ok = false;
        const double value = entityState(entityId).toDouble(&ok);
        if (!ok)
            return false;
        if (condition.contains(QStringLiteral("above"))
                && value <= condition.value(QStringLiteral("above")).toDouble())
            return false;
        if (condition.contains(QStringLiteral("below"))
                && value >= condition.value(QStringLiteral("below")).toDouble())
            return false;
        return true;
    }

    if (type == QLatin1String("state") || type.isEmpty()) {
        QString entityId = conditionEntityId(condition);
        if (entityId.isEmpty())
            entityId = ownerEntityId;
        if (entityId.isEmpty())
            return true;
        const QString state = entityState(entityId);
        if (condition.contains(QStringLiteral("state_not"))) {
            const QStringList notStates = stringListOf(condition.value(QStringLiteral("state_not")));
            return !notStates.contains(state);
        }
        if (condition.contains(QStringLiteral("state"))) {
            const QStringList states = stringListOf(condition.value(QStringLiteral("state")));
            return states.contains(state);
        }
        return isOn(entityId);
    }

    if (type == QLatin1String("template")) {
        // Templates are rendered asynchronously; treat missing as visible.
        return true;
    }

    return true;
}

QVariantList LovelaceCoordinator::filterEntities(const QVariantMap &card) const
{
    QStringList entities = stringListOf(card.value(QStringLiteral("entities")));
    if (entities.isEmpty()) {
        const QString domain = card.value(QStringLiteral("domain")).toString();
        QHash<QString, QVariantMap>::const_iterator it = m_entities.constBegin();
        for (; it != m_entities.constEnd(); ++it) {
            if (domain.isEmpty() || domainOfEntity(it.key()) == domain)
                entities.append(it.key());
        }
        entities.sort();
    }
    QVariantList out;
    const QVariantList conditions = variantListOf(card.value(QStringLiteral("state_filter")).isValid()
            ? card.value(QStringLiteral("state_filter"))
            : card.value(QStringLiteral("conditions")));
    for (int i = 0; i < entities.size(); ++i) {
        const QString entityId = entities.at(i);
        if (isEntityHidden(entityId))
            continue;
        if (conditions.isEmpty()) {
            out.append(entityId);
            continue;
        }
        bool match = false;
        for (int c = 0; c < conditions.size(); ++c) {
            QVariantMap cond = conditions.at(c).toMap();
            if (cond.isEmpty()) {
                cond.insert(QStringLiteral("state"), conditions.at(c).toString());
            }
            cond.insert(QStringLiteral("entity"), entityId);
            if (evalCondition(cond)) {
                match = true;
                break;
            }
        }
        if (match)
            out.append(entityId);
    }
    return out;
}

QString LovelaceCoordinator::defaultActionType(const QString &entityId, bool icon) const
{
    if (icon && isToggleable(entityId))
        return QStringLiteral("toggle");
    if (domainOfEntity(entityId) == QLatin1String("scene")
            || domainOfEntity(entityId) == QLatin1String("script")
            || domainOfEntity(entityId) == QLatin1String("button")
            || domainOfEntity(entityId) == QLatin1String("input_button"))
        return QStringLiteral("toggle");
    return QStringLiteral("more-info");
}

// HA button / shortcut cards default tap to toggle (not more-info), even for
// lights and switches. Hold stays more-info via handleCardHold.
static bool cardDefaultsTapToToggle(const QVariantMap &card)
{
    const QString type = card.value(QStringLiteral("type")).toString();
    return type == QLatin1String("button") || type == QLatin1String("shortcut");
}

static QString cardActionEntityId(const QVariantMap &card)
{
    const QString entity = card.value(QStringLiteral("entity")).toString();
    if (!entity.isEmpty())
        return entity;
    // picture-glance / picture-entity often only set camera_image.
    return card.value(QStringLiteral("camera_image")).toString();
}

void LovelaceCoordinator::handleCardTap(const QVariantMap &card)
{
    QVariantMap action = card.value(QStringLiteral("tap_action")).toMap();
    const QString entityId = cardActionEntityId(card);
    if (action.isEmpty()) {
        action.insert(QStringLiteral("action"),
                      cardDefaultsTapToToggle(card)
                      ? QStringLiteral("toggle")
                      : defaultActionType(entityId, false));
    }
    attachCardConfirmation(&action, card);
    performAction(action, entityId);
}

void LovelaceCoordinator::handleCardHold(const QVariantMap &card)
{
    QVariantMap action = card.value(QStringLiteral("hold_action")).toMap();
    const QString entityId = cardActionEntityId(card);
    if (action.isEmpty())
        action.insert(QStringLiteral("action"), QStringLiteral("more-info"));
    attachCardConfirmation(&action, card);
    performAction(action, entityId);
}

void LovelaceCoordinator::handleCardDoubleTap(const QVariantMap &card)
{
    QVariantMap action = card.value(QStringLiteral("double_tap_action")).toMap();
    const QString entityId = cardActionEntityId(card);
    if (action.isEmpty())
        return;
    attachCardConfirmation(&action, card);
    performAction(action, entityId);
}

void LovelaceCoordinator::performAction(const QVariantMap &action, const QString &defaultEntityId)
{
    QString type = action.value(QStringLiteral("action")).toString();
    if (type.isEmpty())
        type = QStringLiteral("more-info");
    if (type == QLatin1String("none") || type == QLatin1String("no-op"))
        return;

    QString entityId = action.value(QStringLiteral("entity")).toString();
    if (entityId.isEmpty())
        entityId = action.value(QStringLiteral("target")).toMap().value(QStringLiteral("entity_id")).toString();
    if (entityId.isEmpty())
        entityId = action.value(QStringLiteral("service_data")).toMap().value(QStringLiteral("entity_id")).toString();
    if (entityId.isEmpty())
        entityId = action.value(QStringLiteral("data")).toMap().value(QStringLiteral("entity_id")).toString();
    if (entityId.isEmpty())
        entityId = defaultEntityId;
    if (entityId.isEmpty()) {
        QString service = action.value(QStringLiteral("service")).toString();
        if (service.isEmpty())
            service = action.value(QStringLiteral("perform_action")).toString();
        if (service.startsWith(QLatin1String("script."))
                && service != QLatin1String("script.turn_on")
                && service != QLatin1String("script.turn_off")
                && service != QLatin1String("script.toggle")) {
            entityId = service;
        }
    }

    if (requestConfirmationIfNeeded(action, entityId))
        return;

    if (type == QLatin1String("toggle")) {
        toggle(entityId);
        return;
    }
    if (type == QLatin1String("more-info")) {
        openMoreInfo(entityId);
        return;
    }
    if (type == QLatin1String("navigate")) {
        const QString path = action.value(QStringLiteral("navigation_path")).toString();
        m_pendingNavigate = path;
        emit pendingNavigateChanged();
        return;
    }
    if (type == QLatin1String("url")) {
        m_pendingUrl = action.value(QStringLiteral("url_path")).toString();
        emit pendingUrlChanged();
        return;
    }
    if (type == QLatin1String("call-service") || type == QLatin1String("perform-action")) {
        QString domain = action.value(QStringLiteral("domain")).toString();
        QString service = action.value(QStringLiteral("service")).toString();
        if (service.isEmpty())
            service = action.value(QStringLiteral("perform_action")).toString();
        if (domain.isEmpty() && service.contains(QLatin1Char('.'))) {
            const int dot = service.indexOf(QLatin1Char('.'));
            domain = service.left(dot);
            service = service.mid(dot + 1);
        }
        QVariantMap data = action.value(QStringLiteral("service_data")).toMap();
        if (data.isEmpty())
            data = action.value(QStringLiteral("data")).toMap();
        // Areas, devices, labels and entity lists all live in target. Like the
        // web UI, do not add the card's own entity to an explicit action.
        QVariantMap target = action.value(QStringLiteral("target")).toMap();
        const QString named = action.value(QStringLiteral("entity")).toString();
        if (target.isEmpty() && !named.isEmpty() && !data.contains(QStringLiteral("entity_id")))
            target.insert(QStringLiteral("entity_id"), named);
        callServiceForTarget(domain, service, data, target);
        return;
    }
    if (type == QLatin1String("assist")) {
        openWebPath(QStringLiteral("/assist"));
        return;
    }
}

void LovelaceCoordinator::toggle(const QString &entityId)
{
    if (entityId.isEmpty())
        return;
    const QString domain = domainOfEntity(entityId);
    if (domain == QLatin1String("button") || domain == QLatin1String("input_button")) {
        callService(domain, QStringLiteral("press"), QVariantMap(), entityId);
        return;
    }
    if (domain == QLatin1String("scene") || domain == QLatin1String("script")) {
        callService(domain, QStringLiteral("turn_on"), QVariantMap(), entityId);
        return;
    }
    if (domain == QLatin1String("lock")) {
        callService(domain, isOn(entityId) ? QStringLiteral("lock") : QStringLiteral("unlock"),
                    QVariantMap(), entityId);
        return;
    }
    if (domain == QLatin1String("cover")) {
        callService(domain, isOn(entityId) ? QStringLiteral("close_cover") : QStringLiteral("open_cover"),
                    QVariantMap(), entityId);
        return;
    }
    if (domain == QLatin1String("valve")) {
        callService(domain, isOn(entityId) ? QStringLiteral("close_valve") : QStringLiteral("open_valve"),
                    QVariantMap(), entityId);
        return;
    }
    callService(domain, QStringLiteral("toggle"), QVariantMap(), entityId);
}

void LovelaceCoordinator::callService(const QString &domain,
                                      const QString &service,
                                      const QVariantMap &data,
                                      const QString &entityId)
{
    if (!m_socket || domain.isEmpty() || service.isEmpty())
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("call_service"));
    msg.insert(QStringLiteral("domain"), domain);
    msg.insert(QStringLiteral("service"), service);
    QVariantMap serviceData = data;
    if (!entityId.isEmpty() && !serviceData.contains(QStringLiteral("entity_id")))
        serviceData.insert(QStringLiteral("entity_id"), entityId);
    if (!serviceData.isEmpty())
        msg.insert(QStringLiteral("service_data"), QJsonObject::fromVariantMap(serviceData));
    if (!entityId.isEmpty()) {
        QJsonObject target;
        target.insert(QStringLiteral("entity_id"), entityId);
        msg.insert(QStringLiteral("target"), target);
    }
    const int id = m_socket->sendCommand(msg);
    if (!id)
        return;
    beginOptimistic(id, service, serviceData, serviceEntityIds(serviceData, entityId));
}

void LovelaceCoordinator::callServiceForTarget(const QString &domain,
                                               const QString &service,
                                               const QVariantMap &data,
                                               const QVariantMap &target)
{
    if (!m_socket || domain.isEmpty() || service.isEmpty())
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("call_service"));
    msg.insert(QStringLiteral("domain"), domain);
    msg.insert(QStringLiteral("service"), service);
    if (!data.isEmpty())
        msg.insert(QStringLiteral("service_data"), QJsonObject::fromVariantMap(data));
    if (!target.isEmpty())
        msg.insert(QStringLiteral("target"), QJsonObject::fromVariantMap(target));
    const int id = m_socket->sendCommand(msg);
    if (!id)
        return;
    QStringList ids = stringListOf(target.value(QStringLiteral("entity_id")));
    if (ids.isEmpty())
        ids = stringListOf(data.value(QStringLiteral("entity_id")));
    // script.my_script is called as a service of its own.
    const QString direct = domain + QLatin1Char('.') + service;
    if (ids.isEmpty() && m_entities.contains(direct))
        ids.append(direct);
    beginOptimistic(id, service, data, ids);
}

QStringList LovelaceCoordinator::serviceEntityIds(const QVariantMap &data, const QString &entityId) const
{
    QStringList ids = stringListOf(data.value(QStringLiteral("entity_id")));
    if (ids.isEmpty())
        ids = stringListOf(data.value(QStringLiteral("target")).toMap().value(QStringLiteral("entity_id")));
    if (!entityId.isEmpty() && !ids.contains(entityId))
        ids.prepend(entityId);
    QStringList unique;
    for (int i = 0; i < ids.size(); ++i) {
        if (!ids.at(i).isEmpty() && !unique.contains(ids.at(i)))
            unique.append(ids.at(i));
    }
    return unique;
}

QVariantMap LovelaceCoordinator::optimisticEntity(const QString &entityId,
                                                  const QString &service,
                                                  const QVariantMap &data) const
{
    QVariantMap entity = m_entities.value(entityId);
    if (entity.isEmpty())
        return QVariantMap();

    const QString entityDomain = domainOfEntity(entityId);
    QString state = entity.value(QStringLiteral("state")).toString();
    QVariantMap attrs = entity.value(QStringLiteral("attributes")).toMap();
    bool changed = false;

    auto setState = [&](const QString &next) {
        if (next.isEmpty() || state == next)
            return;
        state = next;
        changed = true;
    };
    auto setAttr = [&](const QString &key, const QVariant &value) {
        if (!value.isValid() || attrs.value(key) == value)
            return;
        attrs.insert(key, value);
        changed = true;
    };

    if (service == QLatin1String("toggle")) {
        if (entityDomain == QLatin1String("lock"))
            setState(isOn(entityId) ? QStringLiteral("locked") : QStringLiteral("unlocked"));
        else if (entityDomain == QLatin1String("cover") || entityDomain == QLatin1String("valve"))
            setState(isOn(entityId) ? QStringLiteral("closed") : QStringLiteral("open"));
        else if (entityDomain == QLatin1String("climate")
                 || entityDomain == QLatin1String("water_heater")
                 || entityDomain == QLatin1String("humidifier")) {
            if (isOn(entityId))
                setState(QStringLiteral("off"));
        } else {
            setState(isOn(entityId) ? QStringLiteral("off") : QStringLiteral("on"));
        }
    } else if (service == QLatin1String("turn_off")) {
        if (entityDomain == QLatin1String("lock"))
            setState(QStringLiteral("locked"));
        else if (entityDomain == QLatin1String("cover") || entityDomain == QLatin1String("valve"))
            setState(QStringLiteral("closed"));
        else
            setState(QStringLiteral("off"));
        if (entityDomain == QLatin1String("light"))
            setAttr(QStringLiteral("brightness"), 0);
    } else if (service == QLatin1String("turn_on")) {
        if (entityDomain == QLatin1String("lock"))
            setState(QStringLiteral("unlocked"));
        else if (entityDomain == QLatin1String("cover") || entityDomain == QLatin1String("valve"))
            setState(QStringLiteral("open"));
        else if (entityDomain != QLatin1String("climate")
                 && entityDomain != QLatin1String("water_heater")
                 && entityDomain != QLatin1String("humidifier"))
            setState(QStringLiteral("on"));
    } else if (service == QLatin1String("lock")) {
        setState(QStringLiteral("locked"));
    } else if (service == QLatin1String("unlock")) {
        setState(QStringLiteral("unlocked"));
    } else if (service == QLatin1String("open_cover") || service == QLatin1String("open_valve")) {
        // Keep the real position. Snapping to open hid the opening state.
        setState(QStringLiteral("opening"));
    } else if (service == QLatin1String("close_cover") || service == QLatin1String("close_valve")) {
        setState(QStringLiteral("closing"));
    } else if (service == QLatin1String("media_play")) {
        setState(QStringLiteral("playing"));
    } else if (service == QLatin1String("media_pause")) {
        setState(QStringLiteral("paused"));
    } else if (service == QLatin1String("media_play_pause")) {
        setState(state == QLatin1String("playing") ? QStringLiteral("paused") : QStringLiteral("playing"));
    } else if (service == QLatin1String("media_stop")) {
        setState(QStringLiteral("idle"));
    } else if (service == QLatin1String("alarm_disarm")) {
        setState(QStringLiteral("disarmed"));
    } else if (service.startsWith(QLatin1String("alarm_arm_"))) {
        setState(QStringLiteral("armed_") + service.mid(QStringLiteral("alarm_arm_").size()));
    } else if (service == QLatin1String("set_hvac_mode")) {
        setState(data.value(QStringLiteral("hvac_mode")).toString());
        setAttr(QStringLiteral("hvac_mode"), data.value(QStringLiteral("hvac_mode")));
    } else if (service == QLatin1String("select_option")) {
        setState(data.value(QStringLiteral("option")).toString());
    } else if (service == QLatin1String("set_value") || service == QLatin1String("set_datetime")) {
        QVariant value;
        if (data.contains(QStringLiteral("value")))
            value = data.value(QStringLiteral("value"));
        else if (data.contains(QStringLiteral("datetime")))
            value = data.value(QStringLiteral("datetime"));
        else if (data.contains(QStringLiteral("date")) && data.contains(QStringLiteral("time")))
            value = data.value(QStringLiteral("date")).toString() + QLatin1Char(' ')
                    + data.value(QStringLiteral("time")).toString();
        else if (data.contains(QStringLiteral("time")))
            value = data.value(QStringLiteral("time"));
        else if (data.contains(QStringLiteral("date")))
            value = data.value(QStringLiteral("date"));
        if (value.isValid())
            setState(value.toString());
    }

    if (data.contains(QStringLiteral("brightness"))) {
        setAttr(QStringLiteral("brightness"), data.value(QStringLiteral("brightness")));
        setState(QStringLiteral("on"));
    } else if (data.contains(QStringLiteral("brightness_pct"))) {
        const int pct = qBound(0, data.value(QStringLiteral("brightness_pct")).toInt(), 100);
        setAttr(QStringLiteral("brightness"), qRound(pct * 255 / 100.0));
        setState(pct > 0 ? QStringLiteral("on") : QStringLiteral("off"));
    }
    if (data.contains(QStringLiteral("color_temp")))
        setAttr(QStringLiteral("color_temp"), data.value(QStringLiteral("color_temp")));
    if (data.contains(QStringLiteral("color_temp_kelvin")))
        setAttr(QStringLiteral("color_temp_kelvin"), data.value(QStringLiteral("color_temp_kelvin")));
    if (data.contains(QStringLiteral("rgb_color")))
        setAttr(QStringLiteral("rgb_color"), data.value(QStringLiteral("rgb_color")));
    if (data.contains(QStringLiteral("hs_color")))
        setAttr(QStringLiteral("hs_color"), data.value(QStringLiteral("hs_color")));
    if (data.contains(QStringLiteral("temperature")))
        setAttr(QStringLiteral("temperature"), data.value(QStringLiteral("temperature")));
    if (data.contains(QStringLiteral("humidity")))
        setAttr(QStringLiteral("humidity"), data.value(QStringLiteral("humidity")));
    if (data.contains(QStringLiteral("fan_mode")))
        setAttr(QStringLiteral("fan_mode"), data.value(QStringLiteral("fan_mode")));
    if (data.contains(QStringLiteral("swing_mode")))
        setAttr(QStringLiteral("swing_mode"), data.value(QStringLiteral("swing_mode")));
    if (data.contains(QStringLiteral("preset_mode")))
        setAttr(QStringLiteral("preset_mode"), data.value(QStringLiteral("preset_mode")));
    if (data.contains(QStringLiteral("percentage"))) {
        const int pct = data.value(QStringLiteral("percentage")).toInt();
        setAttr(QStringLiteral("percentage"), pct);
        if (entityDomain == QLatin1String("fan"))
            setState(pct > 0 ? QStringLiteral("on") : QStringLiteral("off"));
    }
    if (data.contains(QStringLiteral("volume_level")))
        setAttr(QStringLiteral("volume_level"), data.value(QStringLiteral("volume_level")));
    if (data.contains(QStringLiteral("position"))) {
        const int position = data.value(QStringLiteral("position")).toInt();
        setAttr(QStringLiteral("current_position"), position);
        if (entityDomain == QLatin1String("cover") || entityDomain == QLatin1String("valve"))
            setState(position > 0 ? QStringLiteral("open") : QStringLiteral("closed"));
    }
    if (data.contains(QStringLiteral("tilt_position")))
        setAttr(QStringLiteral("current_tilt_position"), data.value(QStringLiteral("tilt_position")));

    // Attributes whose service field has the same name.
    static const char *const kSameName[] = {
        "effect", "target_temp_low", "target_temp_high", "swing_horizontal_mode",
        "source", "sound_mode", "is_volume_muted", "shuffle", "repeat",
        "oscillating", "direction", "fan_speed", "mode", "operation_mode", "away_mode"
    };
    for (size_t i = 0; i < sizeof(kSameName) / sizeof(kSameName[0]); ++i) {
        const QString key = QLatin1String(kSameName[i]);
        if (data.contains(key) && attrs.contains(key))
            setAttr(key, data.value(key));
    }

    if (!changed)
        return QVariantMap();

    entity.insert(QStringLiteral("state"), state);
    entity.insert(QStringLiteral("attributes"), attrs);
    return entity;
}

bool LovelaceCoordinator::pendingMatches(const QString &entityId, const QVariantMap &state) const
{
    const OptimisticPending pending = m_optimisticPending.value(entityId);
    const QString actualState = state.value(QStringLiteral("state")).toString();
    if (!pending.expectedState.isEmpty()
            && actualState != pending.expectedState
            && !transitionalStateMatches(pending.expectedState, actualState)) {
        return false;
    }
    if (pending.expectedAttrs.isEmpty())
        return true;

    const QVariantMap attrs = state.value(QStringLiteral("attributes")).toMap();
    QVariantMap::const_iterator it = pending.expectedAttrs.constBegin();
    for (; it != pending.expectedAttrs.constEnd(); ++it) {
        if (!variantValuesClose(it.value(), attrs.value(it.key())))
            return false;
    }
    return true;
}

void LovelaceCoordinator::beginOptimistic(int commandId,
                                          const QString &service,
                                          const QVariantMap &data,
                                          const QStringList &entityIds)
{
    if (entityIds.isEmpty())
        return;

    const qint64 deadline = QDateTime::currentMSecsSinceEpoch() + kOptimisticTimeoutMs;
    QStringList tracked;
    for (int i = 0; i < entityIds.size(); ++i) {
        const QString entityId = entityIds.at(i);
        if (entityId.isEmpty())
            continue;
        OptimisticPending pending;
        pending.snapshot = m_entities.value(entityId);
        pending.optimistic = optimisticEntity(entityId, service, data);
        pending.commandId = commandId;
        pending.deadlineMs = deadline;
        if (!pending.optimistic.isEmpty()) {
            pending.expectedState = pending.optimistic.value(QStringLiteral("state")).toString();
            if (pending.expectedState == pending.snapshot.value(QStringLiteral("state")).toString())
                pending.expectedState.clear();
            const QVariantMap oldAttrs = pending.snapshot.value(QStringLiteral("attributes")).toMap();
            const QVariantMap newAttrs = pending.optimistic.value(QStringLiteral("attributes")).toMap();
            QVariantMap::const_iterator it = newAttrs.constBegin();
            for (; it != newAttrs.constEnd(); ++it) {
                if (oldAttrs.value(it.key()) != it.value())
                    pending.expectedAttrs.insert(it.key(), it.value());
            }
            m_entities.insert(entityId, pending.optimistic);
            emit entityChanged(entityId);
        }
        m_optimisticPending.insert(entityId, pending);
        tracked.append(entityId);
    }
    if (tracked.isEmpty())
        return;
    m_serviceCommandEntities.insert(commandId, tracked);
    if (!m_pendingTimer.isActive())
        m_pendingTimer.start();
    bumpStatesRevision();
}

void LovelaceCoordinator::overlayPending(const QString &entityId)
{
    const OptimisticPending pending = m_optimisticPending.value(entityId);
    if (pending.optimistic.isEmpty())
        return;
    m_entities.insert(entityId, pending.optimistic);
}

void LovelaceCoordinator::reconcilePendingStates()
{
    const QStringList ids = m_optimisticPending.keys();
    for (int i = 0; i < ids.size(); ++i) {
        const QString entityId = ids.at(i);
        const QVariantMap current = m_entities.value(entityId);
        if (current.isEmpty() || pendingMatches(entityId, current))
            m_optimisticPending.remove(entityId);
        else
            overlayPending(entityId);
    }
    if (m_optimisticPending.isEmpty())
        m_pendingTimer.stop();
}

void LovelaceCoordinator::finishPending(const QString &entityId, bool revert)
{
    if (!m_optimisticPending.contains(entityId))
        return;
    const OptimisticPending pending = m_optimisticPending.take(entityId);
    if (revert && !pending.snapshot.isEmpty()) {
        m_entities.insert(entityId, pending.snapshot);
        emit entityChanged(entityId);
    }
    if (m_optimisticPending.isEmpty())
        m_pendingTimer.stop();
}

void LovelaceCoordinator::finishServiceCommand(int commandId, bool success)
{
    const QStringList entityIds = m_serviceCommandEntities.take(commandId);
    bool changed = false;
    for (int i = 0; i < entityIds.size(); ++i) {
        const QString entityId = entityIds.at(i);
        if (!m_optimisticPending.contains(entityId))
            continue;
        const OptimisticPending pending = m_optimisticPending.value(entityId);
        if (pending.commandId != commandId)
            continue;
        if (!success) {
            finishPending(entityId, true);
            changed = true;
            continue;
        }
        // Commands that do not change entity state still need the spinner
        // to stop once Home Assistant has accepted them.
        if (pending.optimistic.isEmpty()) {
            m_optimisticPending.remove(entityId);
            changed = true;
        }
    }
    if (m_optimisticPending.isEmpty())
        m_pendingTimer.stop();
    if (changed)
        bumpStatesRevision();
}

void LovelaceCoordinator::clearOptimisticPending()
{
    if (m_optimisticPending.isEmpty() && m_serviceCommandEntities.isEmpty()) {
        m_pendingTimer.stop();
        return;
    }
    m_optimisticPending.clear();
    m_serviceCommandEntities.clear();
    m_pendingTimer.stop();
    bumpStatesRevision();
}

void LovelaceCoordinator::onPendingTimeout()
{
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    const QStringList ids = m_optimisticPending.keys();
    bool changed = false;
    for (int i = 0; i < ids.size(); ++i) {
        const QString entityId = ids.at(i);
        const OptimisticPending pending = m_optimisticPending.value(entityId);
        if (pending.deadlineMs > now)
            continue;
        m_optimisticPending.remove(entityId);
        changed = true;
    }
    if (m_optimisticPending.isEmpty())
        m_pendingTimer.stop();
    if (changed)
        bumpStatesRevision();
}

void LovelaceCoordinator::openMoreInfo(const QString &entityId)
{
    if (entityId.isEmpty())
        return;
    m_pendingMoreInfo = entityId;
    emit pendingMoreInfoChanged();
}

void LovelaceCoordinator::openWebPath(const QString &path, bool chromeless)
{
    m_pendingWebPath = path;
    m_pendingWebChromeless = chromeless;
    emit pendingWebPathChanged();
}

void LovelaceCoordinator::clearPendingNavigate()
{
    if (m_pendingNavigate.isEmpty())
        return;
    m_pendingNavigate.clear();
    emit pendingNavigateChanged();
}

void LovelaceCoordinator::clearPendingUrl()
{
    if (m_pendingUrl.isEmpty())
        return;
    m_pendingUrl.clear();
    emit pendingUrlChanged();
}

void LovelaceCoordinator::clearPendingMoreInfo()
{
    if (m_pendingMoreInfo.isEmpty())
        return;
    m_pendingMoreInfo.clear();
    emit pendingMoreInfoChanged();
}

void LovelaceCoordinator::clearPendingWebPath()
{
    if (m_pendingWebPath.isEmpty() && !m_pendingWebChromeless)
        return;
    m_pendingWebPath.clear();
    m_pendingWebChromeless = false;
    emit pendingWebPathChanged();
}

void LovelaceCoordinator::attachCardConfirmation(QVariantMap *action, const QVariantMap &card) const
{
    if (!action || action->contains(QStringLiteral("confirmation")))
        return;
    if (!card.contains(QStringLiteral("confirmation")))
        return;
    action->insert(QStringLiteral("confirmation"), card.value(QStringLiteral("confirmation")));
}

bool LovelaceCoordinator::confirmationRequired(const QVariant &confirmation) const
{
    if (!confirmation.isValid() || confirmation.isNull())
        return false;
    if (confirmation.type() == QVariant::Bool)
        return confirmation.toBool();
    if (confirmation.type() == QVariant::String) {
        const QString text = confirmation.toString().trimmed().toLower();
        return text != QLatin1String("false") && text != QLatin1String("0")
                && text != QLatin1String("no");
    }

    const QVariantMap map = confirmation.toMap();
    if (map.isEmpty() && confirmation.type() != QVariant::Map)
        return false;

    const QVariantList exemptions = map.value(QStringLiteral("exemptions")).toList();
    for (int i = 0; i < exemptions.size(); ++i) {
        const QString user = exemptions.at(i).toMap().value(QStringLiteral("user")).toString();
        if (!user.isEmpty() && user == m_userId)
            return false;
    }
    return true;
}

QVariantMap LovelaceCoordinator::buildConfirmationPrompt(const QVariant &confirmation,
                                                         const QString &entityId) const
{
    QVariantMap map;
    if (confirmation.type() == QVariant::Map)
        map = confirmation.toMap();

    QString title = map.value(QStringLiteral("title")).toString().trimmed();
    QString text = map.value(QStringLiteral("text")).toString().trimmed();
    if (text.isEmpty() && confirmation.type() == QVariant::String) {
        const QString raw = confirmation.toString().trimmed();
        if (raw.compare(QLatin1String("true"), Qt::CaseInsensitive) != 0)
            text = raw;
    }

    const QString name = entityId.isEmpty() ? QString() : friendlyName(entityId);
    const bool isScript = domainOfEntity(entityId) == QLatin1String("script");
    if (title.isEmpty()) {
        if (isScript && !name.isEmpty())
            title = HelmsmanI18n::instance()->translation(QStringLiteral("running_name")).arg(name);
        else if (!name.isEmpty())
            title = HelmsmanI18n::instance()->translation(QStringLiteral("wants_to_run")).arg(name);
        else
            title = HelmsmanI18n::instance()->translation(QStringLiteral("wants_to_perform_this_action"));
    }

    QString confirmText = map.value(QStringLiteral("confirm_text")).toString().trimmed();
    QString dismissText = map.value(QStringLiteral("dismiss_text")).toString().trimmed();
    if (confirmText.isEmpty())
        confirmText = isScript
                ? HelmsmanI18n::instance()->translation(QStringLiteral("run"))
                : HelmsmanI18n::instance()->translation(QStringLiteral("allow"));
    if (dismissText.isEmpty())
        dismissText = isScript
                ? HelmsmanI18n::instance()->translation(QStringLiteral("cancel"))
                : HelmsmanI18n::instance()->translation(QStringLiteral("deny"));

    QVariantMap prompt;
    prompt.insert(QStringLiteral("active"), true);
    prompt.insert(QStringLiteral("entityId"), entityId);
    prompt.insert(QStringLiteral("name"), name);
    prompt.insert(QStringLiteral("title"), title);
    prompt.insert(QStringLiteral("text"), text);
    prompt.insert(QStringLiteral("confirmText"), confirmText);
    prompt.insert(QStringLiteral("dismissText"), dismissText);
    return prompt;
}

bool LovelaceCoordinator::requestConfirmationIfNeeded(const QVariantMap &action,
                                                      const QString &entityId)
{
    if (action.value(QStringLiteral("confirmed")).toBool())
        return false;
    const QVariant confirmation = action.value(QStringLiteral("confirmation"));
    if (!confirmationRequired(confirmation))
        return false;

    m_pendingConfirmedAction = action;
    m_pendingConfirmedAction.insert(QStringLiteral("confirmed"), true);
    m_pendingActionEntityId = entityId;
    m_pendingConfirmation = buildConfirmationPrompt(confirmation, entityId);
    emit pendingConfirmationChanged();
    return true;
}

void LovelaceCoordinator::clearPendingConfirmation()
{
    if (m_pendingConfirmation.isEmpty() && m_pendingConfirmedAction.isEmpty()
            && m_pendingActionEntityId.isEmpty()) {
        return;
    }
    m_pendingConfirmation.clear();
    m_pendingConfirmedAction.clear();
    m_pendingActionEntityId.clear();
    emit pendingConfirmationChanged();
}

void LovelaceCoordinator::confirmPendingAction()
{
    if (m_pendingConfirmedAction.isEmpty()) {
        clearPendingConfirmation();
        return;
    }
    const QVariantMap action = m_pendingConfirmedAction;
    const QString entityId = m_pendingActionEntityId;
    clearPendingConfirmation();
    performAction(action, entityId);
}

void LovelaceCoordinator::cancelPendingAction()
{
    clearPendingConfirmation();
}

void LovelaceCoordinator::fetchHistory(const QStringList &entityIds, int hours)
{
    if (entityIds.isEmpty() || m_baseUrl.isEmpty() || m_accessToken.isEmpty())
        return;
    const QDateTime start = QDateTime::currentDateTimeUtc().addSecs(-hours * 3600);
    QString path = QStringLiteral("/api/history/period/%1")
            .arg(start.toString(Qt::ISODate));
    QUrlQuery query;
    query.addQueryItem(QStringLiteral("filter_entity_id"), entityIds.join(QLatin1Char(',')));
    query.addQueryItem(QStringLiteral("minimal_response"), QStringLiteral("true"));
    query.addQueryItem(QStringLiteral("significant_changes_only"), QStringLiteral("false"));
    getJson(path + QLatin1Char('?') + query.toString(QUrl::FullyEncoded),
            QStringLiteral("history"), entityIds.join(QLatin1Char(',')));
}

void LovelaceCoordinator::fetchHistoryRange(const QStringList &entityIds,
                                            const QString &startIso,
                                            const QString &endIso)
{
    if (entityIds.isEmpty() || m_baseUrl.isEmpty() || m_accessToken.isEmpty())
        return;
    QDateTime start = QDateTime::fromString(startIso, Qt::ISODate);
    QDateTime end = QDateTime::fromString(endIso, Qt::ISODate);
    if (!start.isValid())
        start = QDateTime::currentDateTimeUtc().addSecs(-24 * 3600);
    if (!end.isValid())
        end = QDateTime::currentDateTimeUtc();
    start = start.toUTC();
    end = end.toUTC();
    if (end < start)
        qSwap(start, end);

    QString path = QStringLiteral("/api/history/period/%1")
            .arg(start.toString(Qt::ISODate));
    QUrlQuery query;
    query.addQueryItem(QStringLiteral("filter_entity_id"), entityIds.join(QLatin1Char(',')));
    query.addQueryItem(QStringLiteral("minimal_response"), QStringLiteral("true"));
    query.addQueryItem(QStringLiteral("significant_changes_only"), QStringLiteral("false"));
    query.addQueryItem(QStringLiteral("end_time"), end.toString(Qt::ISODate));
    getJson(path + QLatin1Char('?') + query.toString(QUrl::FullyEncoded),
            QStringLiteral("history"), entityIds.join(QLatin1Char(',')));
}

void LovelaceCoordinator::fetchStatistics(const QStringList &entityIds)
{
    if (!m_socket || entityIds.isEmpty())
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("recorder/statistics_during_period"));
    msg.insert(QStringLiteral("start_time"),
               QDateTime::currentDateTimeUtc().addDays(-1).toString(Qt::ISODate));
    QJsonArray ids;
    for (int i = 0; i < entityIds.size(); ++i)
        ids.append(entityIds.at(i));
    msg.insert(QStringLiteral("statistic_ids"), ids);
    msg.insert(QStringLiteral("period"), QStringLiteral("hour"));
    m_socket->sendCommand(msg);
}

void LovelaceCoordinator::prefetchMedia(const QString &path)
{
    if (path.isEmpty())
        return;
    // A data URI already carries the picture, so handing it back untouched is
    // both the fastest path and the only correct one: resolving it against the
    // Home Assistant base URL turns the payload into a bogus request.
    if (path.startsWith(QLatin1String("data:"))) {
        emit mediaCached(path, path);
        return;
    }
    if (m_mediaCache.contains(path)) {
        emit mediaCached(path, m_mediaCache.value(path));
        return;
    }
    // Several cards can point at the same picture, so one request per path is
    // enough until it either lands in the cache or fails.
    if (m_mediaPending.contains(path))
        return;
    m_mediaPending.insert(path);
    // Media browser references carry no host and are signed by Home Assistant,
    // so they have to be resolved over the websocket before they can be read.
    if (path.startsWith(QLatin1String("media-source://"))) {
        resolveMediaSource(path);
        return;
    }
    getMedia(QUrl(resolveMedia(path)), path);
}

QString LovelaceCoordinator::cachedMediaUrl(const QString &path) const
{
    if (path.startsWith(QLatin1String("data:")))
        return path;
    return m_mediaCache.value(path);
}

QString LovelaceCoordinator::cameraPath(const QString &entityId) const
{
    if (entityId.isEmpty())
        return QString();
    return QStringLiteral("/api/camera_proxy/%1").arg(entityId);
}

// Lovelace picture options accept either a path or a media browser reference
// such as { media_content_id: "media-source://image_upload/<id>" }. Anything
// else has to be rejected here: stringifying a map yields "[object Object]",
// which used to be requested from Home Assistant verbatim.
QString LovelaceCoordinator::mediaPathOf(const QVariant &value) const
{
    const QVariantMap map = value.toMap();
    if (!map.isEmpty())
        return map.value(QStringLiteral("media_content_id")).toString();
    if (value.type() == QVariant::String || value.type() == QVariant::Url)
        return value.toString();
    return QString();
}

QString LovelaceCoordinator::resolveMedia(const QString &path) const
{
    if (path.isEmpty())
        return QString();
    if (path.startsWith(QLatin1String("http://"))
            || path.startsWith(QLatin1String("https://"))
            || path.startsWith(QLatin1String("file://")))
        return path;
    QString base = m_baseUrl;
    if (base.endsWith(QLatin1Char('/')))
        base.chop(1);
    if (path.startsWith(QLatin1Char('/')))
        return base + path;
    return base + QLatin1Char('/') + path;
}

void LovelaceCoordinator::renderTemplate(const QString &templateText, const QString &key)
{
    if (!m_socket || templateText.isEmpty())
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("render_template"));
    msg.insert(QStringLiteral("template"), templateText);
    const int id = m_socket->sendCommand(msg);
    if (id)
        m_templateKeys.insert(id, key);
}

QString LovelaceCoordinator::templateValue(const QString &key) const
{
    return m_templates.value(key);
}

void LovelaceCoordinator::fetchCalendar(const QString &entityId)
{
    fetchCalendarRange(entityId,
                       QDateTime::currentDateTimeUtc().toString(Qt::ISODate),
                       QDateTime::currentDateTimeUtc().addDays(7).toString(Qt::ISODate));
}

// Calendars are read over REST because the websocket API has no list command
// for them; this is the same endpoint the Home Assistant frontend uses.
void LovelaceCoordinator::fetchCalendarRange(const QString &entityId,
                                             const QString &start,
                                             const QString &end)
{
    if (entityId.isEmpty())
        return;
    QUrlQuery query;
    query.addQueryItem(QStringLiteral("start"), start);
    query.addQueryItem(QStringLiteral("end"), end);
    getJson(QStringLiteral("/api/calendars/") + entityId + QLatin1Char('?')
            + query.toString(QUrl::FullyEncoded),
            QStringLiteral("calendar"), entityId);
}

void LovelaceCoordinator::fetchTodo(const QString &entityId)
{
    if (!m_socket || entityId.isEmpty())
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("todo/item/list"));
    msg.insert(QStringLiteral("entity_id"), entityId);
    const int id = m_socket->sendCommand(msg);
    if (id)
        m_todoById.insert(id, entityId);
}

void LovelaceCoordinator::setTodoItem(const QString &entityId, const QString &item, bool checked)
{
    if (entityId.isEmpty() || item.isEmpty())
        return;
    QVariantMap data;
    data.insert(QStringLiteral("item"), item);
    data.insert(QStringLiteral("status"),
                checked ? QStringLiteral("completed") : QStringLiteral("needs_action"));
    callService(QStringLiteral("todo"), QStringLiteral("update_item"), data, entityId);
}

void LovelaceCoordinator::renameTodoItem(const QString &entityId,
                                         const QString &item,
                                         const QString &summary)
{
    const QString text = summary.trimmed();
    if (entityId.isEmpty() || item.isEmpty() || text.isEmpty())
        return;
    QVariantMap data;
    data.insert(QStringLiteral("item"), item);
    data.insert(QStringLiteral("rename"), text);
    callService(QStringLiteral("todo"), QStringLiteral("update_item"), data, entityId);
}

void LovelaceCoordinator::addTodoItem(const QString &entityId, const QString &summary)
{
    const QString text = summary.trimmed();
    if (entityId.isEmpty() || text.isEmpty())
        return;
    QVariantMap data;
    data.insert(QStringLiteral("item"), text);
    callService(QStringLiteral("todo"), QStringLiteral("add_item"), data, entityId);
}

void LovelaceCoordinator::removeTodoItem(const QString &entityId, const QString &item)
{
    if (entityId.isEmpty() || item.isEmpty())
        return;
    QVariantMap data;
    data.insert(QStringLiteral("item"), item);
    callService(QStringLiteral("todo"), QStringLiteral("remove_item"), data, entityId);
}

void LovelaceCoordinator::moveTodoItem(const QString &entityId,
                                       const QString &uid,
                                       const QString &previousUid)
{
    if (!m_socket || entityId.isEmpty() || uid.isEmpty())
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("todo/item/move"));
    msg.insert(QStringLiteral("entity_id"), entityId);
    msg.insert(QStringLiteral("uid"), uid);
    if (!previousUid.isEmpty())
        msg.insert(QStringLiteral("previous_uid"), previousUid);
    const int id = m_socket->sendCommand(msg);
    if (id)
        m_todoRefreshById.insert(id, entityId);
}

QVariantList LovelaceCoordinator::calendarEvents(const QString &entityId) const
{
    return m_calendarEvents.value(entityId);
}

QVariantList LovelaceCoordinator::todoItems(const QString &entityId) const
{
    return m_todoItems.value(entityId);
}

void LovelaceCoordinator::signFrigateStreamPath(const QString &clientId,
                                                const QString &cameraName,
                                                bool legacyPath,
                                                const QString &key)
{
    if (key.isEmpty() || clientId.isEmpty() || cameraName.isEmpty()) {
        emit frigateStreamPathFailed(key, QStringLiteral("Frigate camera information is incomplete."));
        return;
    }
    if (!m_socket || !m_socket->authenticated()) {
        emit frigateStreamPathFailed(key, QStringLiteral("Home Assistant is disconnected."));
        return;
    }

    const QByteArray encodedClient = QUrl::toPercentEncoding(clientId);
    const QByteArray encodedCamera = QUrl::toPercentEncoding(cameraName);
    const QString path = legacyPath
            ? QStringLiteral("/api/frigate/%1/mse/api/ws?src=%2")
              .arg(QString::fromLatin1(encodedClient), QString::fromLatin1(encodedCamera))
            : QStringLiteral("/api/frigate/%1/go2rtc/ws/api/ws?src=%2")
              .arg(QString::fromLatin1(encodedClient), QString::fromLatin1(encodedCamera));

    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("auth/sign_path"));
    msg.insert(QStringLiteral("path"), path);
    const int id = m_socket->sendCommand(msg);
    if (id == 0) {
        emit frigateStreamPathFailed(key, QStringLiteral("Home Assistant is disconnected."));
        return;
    }
    m_frigateStreamPathRequests.insert(id, key);
}

bool LovelaceCoordinator::mediaPlayerCanBrowse(const QString &entityId) const
{
    if (domainOfEntity(entityId) != QLatin1String("media_player"))
        return false;
    if (!isAvailable(entityId) || isEntityDisabled(entityId))
        return false;
    const int features = attribute(entityId, QStringLiteral("supported_features")).toInt();
    return (features & kMediaPlayerBrowseMedia) != 0;
}

QString LovelaceCoordinator::localMediaBrowserId()
{
    return QString::fromLatin1(kLocalMediaBrowserId);
}

QVariantList LovelaceCoordinator::browseableMediaPlayers() const
{
    QVariantList out;
    // Same role as HA's "Web browser" target: browse media sources and open
    // files in the client instead of casting them to a speaker/TV.
    QVariantMap local;
    local.insert(QStringLiteral("entity_id"), localMediaBrowserId());
    local.insert(QStringLiteral("name"),
                 HelmsmanI18n::instance()
                 ? HelmsmanI18n::instance()->translation(QStringLiteral("media_browser_local"))
                 : QStringLiteral("Local"));
    local.insert(QStringLiteral("icon"), QStringLiteral("mdi:folder-home"));
    out.append(local);

    QVariantList players;
    QHash<QString, QVariantMap>::const_iterator it = m_entities.constBegin();
    for (; it != m_entities.constEnd(); ++it) {
        const QString entityId = it.key();
        if (!mediaPlayerCanBrowse(entityId))
            continue;
        QVariantMap entry;
        entry.insert(QStringLiteral("entity_id"), entityId);
        entry.insert(QStringLiteral("name"), friendlyName(entityId));
        entry.insert(QStringLiteral("icon"), entityIcon(entityId, QStringLiteral("mdi:cast")));
        players.append(entry);
    }
    std::sort(players.begin(), players.end(), [](const QVariant &a, const QVariant &b) {
        return a.toMap().value(QStringLiteral("name")).toString().localeAwareCompare(
                       b.toMap().value(QStringLiteral("name")).toString())
                < 0;
    });
    out += players;
    return out;
}

void LovelaceCoordinator::browseMedia(const QString &entityId,
                                      const QString &mediaContentId,
                                      const QString &mediaContentType)
{
    if (!m_socket || entityId.isEmpty())
        return;
    if (entityId == localMediaBrowserId()) {
        browseMediaSource(mediaContentId);
        return;
    }
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("media_player/browse_media"));
    msg.insert(QStringLiteral("entity_id"), entityId);
    // Root browse omits both; Home Assistant requires them together when set.
    if (!mediaContentId.isEmpty() || !mediaContentType.isEmpty()) {
        msg.insert(QStringLiteral("media_content_id"), mediaContentId);
        msg.insert(QStringLiteral("media_content_type"), mediaContentType);
    }
    const int id = m_socket->sendCommand(msg);
    if (!id)
        return;
    MediaBrowseRequest req;
    req.entityId = entityId;
    req.mediaContentId = mediaContentId;
    m_mediaBrowseById.insert(id, req);
}

void LovelaceCoordinator::browseMediaSource(const QString &mediaContentId)
{
    if (!m_socket)
        return;
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("media_source/browse_media"));
    if (!mediaContentId.isEmpty())
        msg.insert(QStringLiteral("media_content_id"), mediaContentId);
    const int id = m_socket->sendCommand(msg);
    if (!id)
        return;
    MediaBrowseRequest req;
    req.entityId = localMediaBrowserId();
    req.mediaContentId = mediaContentId;
    m_mediaBrowseById.insert(id, req);
}

void LovelaceCoordinator::openBrowsableMedia(const QString &mediaContentId)
{
    if (mediaContentId.isEmpty())
        return;
    if (!m_socket) {
        failMediaOpen(mediaContentId);
        return;
    }
    if (!mediaContentId.startsWith(QLatin1String("media-source://"))) {
        // Already a path/URL the client can fetch or hand to the system.
        const QString absolute = resolveMedia(mediaContentId);
        if (looksLikeImageMedia(mediaContentId, QString())) {
            m_mediaOpenPending.insert(mediaContentId);
            prefetchMedia(mediaContentId);
            if (m_mediaCache.contains(mediaContentId)) {
                m_mediaOpenPending.remove(mediaContentId);
                emit mediaOpenReady(mediaContentId, m_mediaCache.value(mediaContentId),
                                    QStringLiteral("image/*"));
            }
            return;
        }
        if (!QDesktopServices::openUrl(QUrl(absolute)))
            qWarning() << "Helmsman lovelace: system open failed for" << absolute;
        emit mediaOpenReady(mediaContentId, absolute, QString());
        return;
    }
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("media_source/resolve_media"));
    msg.insert(QStringLiteral("media_content_id"), mediaContentId);
    const int id = m_socket->sendCommand(msg);
    if (id)
        m_mediaOpenById.insert(id, mediaContentId);
    else
        failMediaOpen(mediaContentId);
}

void LovelaceCoordinator::failMediaOpen(const QString &path)
{
    m_mediaOpenPending.remove(path);
    emit mediaOpenReady(path, QString(), QString());
}

void LovelaceCoordinator::downloadMediaToDevice(const QString &mediaContentId,
                                                const QString &title)
{
    if (mediaContentId.isEmpty() || m_mediaDownloadTitles.contains(mediaContentId))
        return;
    m_mediaDownloadTitles.insert(mediaContentId, title);
    if (!mediaContentId.startsWith(QLatin1String("media-source://"))) {
        getMedia(QUrl(resolveMedia(mediaContentId)), mediaContentId, 0,
                 QStringLiteral("mediaDownload"));
        return;
    }
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("media_source/resolve_media"));
    msg.insert(QStringLiteral("media_content_id"), mediaContentId);
    const int id = m_socket ? m_socket->sendCommand(msg) : 0;
    if (id)
        m_mediaDownloadById.insert(id, mediaContentId);
    else
        finishMediaDownload(mediaContentId, QString());
}

void LovelaceCoordinator::finishMediaDownload(const QString &mediaContentId,
                                              const QString &savedPath)
{
    m_mediaDownloadTitles.remove(mediaContentId);
    emit mediaDownloadFinished(mediaContentId, savedPath);
}

QString LovelaceCoordinator::saveMediaToPictures(const QByteArray &data, const QString &title,
                                                 const QByteArray &contentType) const
{
    const QString root = QStandardPaths::writableLocation(QStandardPaths::PicturesLocation);
    if (data.isEmpty() || root.isEmpty())
        return QString();
    const QDir dir(root + QStringLiteral("/Helmsman"));
    if (!dir.mkpath(QStringLiteral(".")))
        return QString();

    QString base = title.trimmed();
    base.replace(QRegularExpression(QStringLiteral("[/\\\\:]")), QStringLiteral("_"));
    while (base.startsWith(QLatin1Char('.')))
        base.remove(0, 1);

    // Titles usually are file names. Anything after a dot that is not an image
    // type ("Front door 12.30") belongs to the name.
    static const QStringList known = QStringList()
            << QStringLiteral("jpg") << QStringLiteral("jpeg") << QStringLiteral("png")
            << QStringLiteral("gif") << QStringLiteral("webp") << QStringLiteral("bmp")
            << QStringLiteral("svg") << QStringLiteral("heic") << QStringLiteral("avif");
    QString ext = QFileInfo(base).suffix();
    if (known.contains(ext.toLower())) {
        base.chop(ext.size() + 1);
    } else if (contentType.contains("png") || data.startsWith("\x89PNG")) {
        ext = QStringLiteral("png");
    } else if (contentType.contains("gif") || data.startsWith("GIF8")) {
        ext = QStringLiteral("gif");
    } else if (contentType.contains("webp")) {
        ext = QStringLiteral("webp");
    } else if (contentType.contains("svg")) {
        ext = QStringLiteral("svg");
    } else if (contentType.contains("bmp")) {
        ext = QStringLiteral("bmp");
    } else {
        ext = QStringLiteral("jpg");
    }
    if (base.isEmpty())
        base = QStringLiteral("image");

    QString path = dir.filePath(base + QLatin1Char('.') + ext);
    for (int n = 1; QFileInfo::exists(path); ++n)
        path = dir.filePath(base + QStringLiteral(" (") + QString::number(n)
                            + QStringLiteral(").") + ext);
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly))
        return QString();
    const bool written = file.write(data) == data.size() && file.flush();
    file.close();
    if (!written) {
        file.remove();
        return QString();
    }
    return path;
}

void LovelaceCoordinator::playMedia(const QString &entityId,
                                    const QString &mediaContentId,
                                    const QString &mediaContentType)
{
    if (entityId.isEmpty() || mediaContentId.isEmpty())
        return;
    QVariantMap data;
    data.insert(QStringLiteral("media_content_id"), mediaContentId);
    data.insert(QStringLiteral("media_content_type"), mediaContentType);
    callService(QStringLiteral("media_player"), QStringLiteral("play_media"), data, entityId);
}

void LovelaceCoordinator::setBusy(bool busy)
{
    if (m_busy == busy)
        return;
    m_busy = busy;
    emit busyChanged();
}

void LovelaceCoordinator::setReady(bool ready)
{
    if (m_ready == ready)
        return;
    m_ready = ready;
    qWarning() << kClientName << "lovelace: ready=" << ready
               << "path=" << (m_currentUrlPath.isEmpty() ? QStringLiteral("(default)") : m_currentUrlPath);
    emit readyChanged();
}

void LovelaceCoordinator::setError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    if (!message.isEmpty())
        qWarning() << kClientName << "lovelace: error" << message;
    emit lastErrorChanged();
}

QUrl LovelaceCoordinator::apiUrl(const QString &path) const
{
    if (path.startsWith(QLatin1String("http://")) || path.startsWith(QLatin1String("https://")))
        return QUrl(path);
    QString base = m_baseUrl;
    if (base.endsWith(QLatin1Char('/')))
        base.chop(1);
    if (path.startsWith(QLatin1Char('/')))
        return QUrl(base + path);
    return QUrl(base + QLatin1Char('/') + path);
}

void LovelaceCoordinator::getJson(const QString &path, const QString &kind, const QString &tag)
{
    if (m_accessToken.isEmpty())
        return;
    QNetworkRequest request(apiUrl(path));
    request.setRawHeader("Accept", "application/json");
    request.setRawHeader("User-Agent", kClientName);
    request.setRawHeader("Authorization", QByteArray("Bearer ") + m_accessToken.toUtf8());
    QNetworkReply *reply = m_nam->get(request);
    reply->setProperty("kind", kind);
    reply->setProperty("tag", tag);
    connect(reply, SIGNAL(finished()), this, SLOT(onReplyFinished()));
    connect(reply, SIGNAL(sslErrors(QList<QSslError>)),
            this, SLOT(onSslErrors(QList<QSslError>)));
}

void LovelaceCoordinator::getMedia(const QUrl &url, const QString &tag, int redirects,
                                   const QString &kind)
{
    if (!url.isValid() || tag.isEmpty()) {
        if (kind == QLatin1String("mediaDownload"))
            finishMediaDownload(tag, QString());
        return;
    }

    QNetworkRequest request(url);
    request.setRawHeader("Accept", "image/*,*/*;q=0.8");
    // OSM's tile CDN rejects generic or empty User-Agents with HTTP 403.
    if (url.host().contains(QLatin1String("openstreetmap"))) {
        request.setRawHeader("User-Agent",
                             "Helmsman/" APP_VERSION " (Sailfish OS Home Assistant client)");
    } else {
        request.setRawHeader("User-Agent", kClientName);
    }

    const QUrl homeAssistantUrl(m_baseUrl);
    const bool sameOrigin = url.scheme().compare(homeAssistantUrl.scheme(), Qt::CaseInsensitive) == 0
            && url.host().compare(homeAssistantUrl.host(), Qt::CaseInsensitive) == 0
            && url.port(url.scheme() == QLatin1String("https") ? 443 : 80)
               == homeAssistantUrl.port(homeAssistantUrl.scheme() == QLatin1String("https") ? 443 : 80);
    if (sameOrigin && !m_accessToken.isEmpty())
        request.setRawHeader("Authorization", QByteArray("Bearer ") + m_accessToken.toUtf8());

    QNetworkReply *reply = m_nam->get(request);
    reply->setProperty("kind", kind);
    reply->setProperty("tag", tag);
    reply->setProperty("redirects", redirects);
    connect(reply, SIGNAL(finished()), this, SLOT(onReplyFinished()));
    connect(reply, SIGNAL(sslErrors(QList<QSslError>)),
            this, SLOT(onSslErrors(QList<QSslError>)));
}

void LovelaceCoordinator::resolveMediaSource(const QString &path)
{
    if (!m_socket) {
        m_mediaPending.remove(path);
        return;
    }
    QJsonObject msg;
    msg.insert(QStringLiteral("type"), QStringLiteral("media_source/resolve_media"));
    msg.insert(QStringLiteral("media_content_id"), path);
    const int id = m_socket->sendCommand(msg);
    if (id)
        m_mediaSourceById.insert(id, path);
    else
        m_mediaPending.remove(path);
}

void LovelaceCoordinator::postJson(const QString &path, const QJsonObject &body,
                                   const QString &kind, const QString &tag)
{
    if (m_accessToken.isEmpty())
        return;
    QNetworkRequest request(apiUrl(path));
    request.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    request.setRawHeader("Accept", "application/json");
    request.setRawHeader("User-Agent", kClientName);
    request.setRawHeader("Authorization", QByteArray("Bearer ") + m_accessToken.toUtf8());
    QNetworkReply *reply = m_nam->post(request, QJsonDocument(body).toJson(QJsonDocument::Compact));
    reply->setProperty("kind", kind);
    reply->setProperty("tag", tag);
    connect(reply, SIGNAL(finished()), this, SLOT(onReplyFinished()));
    connect(reply, SIGNAL(sslErrors(QList<QSslError>)),
            this, SLOT(onSslErrors(QList<QSslError>)));
}

void LovelaceCoordinator::onSslErrors(const QList<QSslError> &errors)
{
    Q_UNUSED(errors);
    QNetworkReply *reply = qobject_cast<QNetworkReply *>(sender());
    if (m_ignoreSslErrors && reply)
        reply->ignoreSslErrors();
}

QString LovelaceCoordinator::mediaCachePath(const QString &path, const QString &suffix) const
{
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::CacheLocation)
            + QStringLiteral("/hass-media");
    QDir().mkpath(dir);
    const QByteArray hash = QCryptographicHash::hash(path.toUtf8(), QCryptographicHash::Sha1).toHex();
    QString ext = suffix.isEmpty() ? QStringLiteral(".png") : suffix;
    if (!ext.startsWith(QLatin1Char('.')))
        ext.prepend(QLatin1Char('.'));
    return dir + QLatin1Char('/') + QString::fromLatin1(hash) + ext;
}

void LovelaceCoordinator::onReplyFinished()
{
    QNetworkReply *reply = qobject_cast<QNetworkReply *>(sender());
    if (!reply)
        return;
    reply->deleteLater();
    const QString kind = reply->property("kind").toString();
    const QString tag = reply->property("tag").toString();
    const QByteArray data = reply->readAll();
    if (reply->error() != QNetworkReply::NoError) {
        qWarning() << "Helmsman lovelace:" << kind << "failed" << reply->errorString();
        if (kind == QLatin1String("media")) {
            m_mediaPending.remove(tag);
            if (m_mediaOpenPending.contains(tag))
                failMediaOpen(tag);
        } else if (kind == QLatin1String("mediaDownload")) {
            finishMediaDownload(tag, QString());
        }
        return;
    }
    if (kind == QLatin1String("mediaDownload")) {
        const QUrl redirect = reply->attribute(QNetworkRequest::RedirectionTargetAttribute).toUrl();
        const int redirects = reply->property("redirects").toInt();
        if (redirect.isValid() && redirects < 5) {
            getMedia(reply->url().resolved(redirect), tag, redirects + 1, kind);
            return;
        }
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        QString saved;
        if (status == 0 || (status >= 200 && status < 300)) {
            saved = saveMediaToPictures(
                        data, m_mediaDownloadTitles.value(tag),
                        reply->header(QNetworkRequest::ContentTypeHeader).toByteArray().toLower());
        }
        if (saved.isEmpty())
            qWarning() << "Helmsman lovelace: could not save media, HTTP" << status << tag;
        finishMediaDownload(tag, saved);
        return;
    }
    if (kind == QLatin1String("media")) {
        const QUrl redirect = reply->attribute(QNetworkRequest::RedirectionTargetAttribute).toUrl();
        if (redirect.isValid()) {
            const int redirects = reply->property("redirects").toInt();
            if (redirects >= 5) {
                qWarning() << "Helmsman lovelace: media redirect limit reached for" << tag;
                m_mediaPending.remove(tag);
                if (m_mediaOpenPending.contains(tag))
                    failMediaOpen(tag);
                return;
            }
            // Still pending: the follow-up request carries the same tag.
            getMedia(reply->url().resolved(redirect), tag, redirects + 1);
            return;
        }

        m_mediaPending.remove(tag);

        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        if (status != 0 && (status < 200 || status >= 300)) {
            qWarning() << "Helmsman lovelace: media HTTP" << status << "for" << tag;
            if (m_mediaOpenPending.contains(tag))
                failMediaOpen(tag);
            return;
        }

        // Prefer writing the response bytes as-is. Camera snapshots are large
        // JPEGs; decoding and re-encoding them as PNG on the GUI thread is
        // enough for Sailfish to report Helmsman as not responding when a
        // picture-glance (or any camera card) first loads.
        const QByteArray contentType =
                reply->header(QNetworkRequest::ContentTypeHeader).toByteArray().toLower();
        QString suffix;
        if (contentType.contains("jpeg") || contentType.contains("jpg")
                || data.startsWith("\xFF\xD8"))
            suffix = QStringLiteral(".jpg");
        else if (contentType.contains("png") || data.startsWith("\x89PNG"))
            suffix = QStringLiteral(".png");
        else if (contentType.contains("webp"))
            suffix = QStringLiteral(".webp");
        else if (contentType.contains("gif") || data.startsWith("GIF8"))
            suffix = QStringLiteral(".gif");

        // camera_proxy stills and phone-photo dashboard backgrounds are often
        // multi-megapixel; uploading that as a GL texture has hung hybris.
        // Re-encode a capped JPEG with EXIF orientation applied so QML does
        // not show them rotated 90° and does not decode the full frame.
        const bool cameraProxy = tag.startsWith(QLatin1String("/api/camera_proxy/"));
        const bool stillImage = suffix == QLatin1String(".jpg")
                || suffix == QLatin1String(".png")
                || suffix == QLatin1String(".webp");
        if (stillImage && !data.isEmpty()) {
            QBuffer buffer;
            buffer.setData(data);
            buffer.open(QIODevice::ReadOnly);
            QImageReader reader(&buffer);
            reader.setAutoTransform(true);
            const QSize original = reader.size();
            const int maxEdge = cameraProxy ? 640 : 1920;
            const bool needsScale = original.isValid()
                    && (original.width() > maxEdge || original.height() > maxEdge);
            // Always re-encode camera stills (small). For other media only when
            // oversized, so ordinary icons stay byte-identical and fast.
            if (cameraProxy || needsScale) {
                if (needsScale)
                    reader.setScaledSize(original.scaled(maxEdge, maxEdge, Qt::KeepAspectRatio));
                const QImage scaled = reader.read();
                if (!scaled.isNull()) {
                    const QString filePath = mediaCachePath(tag, QStringLiteral(".jpg"));
                    if (scaled.save(filePath, "JPG", cameraProxy ? 80 : 85)) {
                        const QString url = QStringLiteral("file://") + filePath;
                        m_mediaCache.insert(tag, url);
                        emit mediaCached(tag, url);
                        if (m_mediaOpenPending.remove(tag))
                            emit mediaOpenReady(tag, url, QStringLiteral("image/jpeg"));
                        return;
                    }
                }
                qWarning() << "Helmsman lovelace: image downscale failed for" << tag
                           << "falling back to raw bytes";
            }
        }

        if (!suffix.isEmpty() && !data.isEmpty()) {
            const QString filePath = mediaCachePath(tag, suffix);
            QFile file(filePath);
            if (file.open(QIODevice::WriteOnly | QIODevice::Truncate)
                    && file.write(data) == data.size()) {
                file.flush();
                file.close();
                const QString url = QStringLiteral("file://") + filePath;
                m_mediaCache.insert(tag, url);
                emit mediaCached(tag, url);
                if (m_mediaOpenPending.remove(tag))
                    emit mediaOpenReady(tag, url, QString::fromUtf8(contentType));
                return;
            }
            qWarning() << "Helmsman lovelace: failed to cache raw image for" << tag;
        }

        // Unknown type: decode with EXIF orientation so a PNG cache is upright.
        QBuffer fallbackBuffer;
        fallbackBuffer.setData(data);
        fallbackBuffer.open(QIODevice::ReadOnly);
        QImageReader fallbackReader(&fallbackBuffer);
        fallbackReader.setAutoTransform(true);
        const QImage image = fallbackReader.read();
        if (image.isNull()) {
            qWarning() << "Helmsman lovelace: invalid image response for" << tag
                       << "content-type=" << reply->header(QNetworkRequest::ContentTypeHeader).toString()
                       << "bytes=" << data.size();
            if (m_mediaOpenPending.contains(tag))
                failMediaOpen(tag);
            return;
        }

        const QString filePath = mediaCachePath(tag);
        if (!image.save(filePath, "PNG")) {
            qWarning() << "Helmsman lovelace: failed to cache image for" << tag;
            if (m_mediaOpenPending.contains(tag))
                failMediaOpen(tag);
            return;
        }
        const QString url = QStringLiteral("file://") + filePath;
        m_mediaCache.insert(tag, url);
        emit mediaCached(tag, url);
        if (m_mediaOpenPending.remove(tag))
            emit mediaOpenReady(tag, url, QStringLiteral("image/png"));
        return;
    }
    if (kind == QLatin1String("history")) {
        const QJsonDocument doc = QJsonDocument::fromJson(data);
        const QJsonArray series = doc.array();
        for (int i = 0; i < series.size(); ++i) {
            const QJsonArray points = series.at(i).toArray();
            QVariantList out;
            QString entityId;
            for (int p = 0; p < points.size(); ++p) {
                const QJsonObject obj = points.at(p).toObject();
                if (entityId.isEmpty())
                    entityId = obj.value(QStringLiteral("entity_id")).toString();
                QVariantMap point;
                QString lastChanged = obj.value(QStringLiteral("last_changed")).toString();
                if (lastChanged.isEmpty())
                    lastChanged = obj.value(QStringLiteral("lu")).toString();
                point.insert(QStringLiteral("last_changed"), lastChanged);
                QString state = obj.value(QStringLiteral("state")).toString();
                if (state.isEmpty())
                    state = obj.value(QStringLiteral("s")).toString();
                point.insert(QStringLiteral("state"), state);
                out.append(point);
            }
            if (entityId.isEmpty() && i < tag.split(QLatin1Char(',')).size())
                entityId = tag.split(QLatin1Char(',')).at(i);
            emit historyReady(entityId, out);
        }
        return;
    }
    if (kind == QLatin1String("calendar")) {
        const QJsonDocument doc = QJsonDocument::fromJson(data);
        m_calendarEvents.insert(tag, doc.array().toVariantList());
        emit calendarReady(tag);
        return;
    }
}
