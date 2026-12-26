#ifndef LOVELACECOORDINATOR_H
#define LOVELACECOORDINATOR_H

#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariant>
#include <QVariantList>
#include <QVariantMap>
#include <QHash>
#include <QJsonObject>
#include <QJsonArray>
#include <QSet>
#include <QSslError>
#include <QList>
#include <QUrl>
#include <QTimer>

#include "hasscamerastream.h"

class HassWebsocket;
class QNetworkAccessManager;
class QNetworkReply;

class LovelaceCoordinator : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool ready READ ready NOTIFY readyChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    Q_PROPERTY(QVariantList dashboards READ dashboards NOTIFY dashboardsChanged)
    Q_PROPERTY(QVariantList switcherItems READ switcherItems NOTIFY switcherItemsChanged)
    Q_PROPERTY(QString currentUrlPath READ currentUrlPath WRITE setCurrentUrlPath NOTIFY currentUrlPathChanged)
    Q_PROPERTY(QString defaultUrlPath READ defaultUrlPath NOTIFY defaultUrlPathChanged)
    // False until the user and system default panels have been read. The home
    // page must not fall back to Overview during that gap.
    Q_PROPERTY(bool defaultsReady READ defaultsReady NOTIFY defaultsReadyChanged)
    // True after the user picked a dashboard, or the web UI path was adopted.
    Q_PROPERTY(bool explicitDashboard READ explicitDashboard NOTIFY explicitDashboardChanged)
    Q_PROPERTY(QVariantMap currentConfig READ currentConfig NOTIFY currentConfigChanged)
    Q_PROPERTY(QVariantList views READ views NOTIFY viewsChanged)
    Q_PROPERTY(int currentViewIndex READ currentViewIndex WRITE setCurrentViewIndex NOTIFY currentViewIndexChanged)
    Q_PROPERTY(QVariantMap currentView READ currentView NOTIFY currentViewChanged)
    Q_PROPERTY(int configsRevision READ configsRevision NOTIFY configsRevisionChanged)
    Q_PROPERTY(int statesRevision READ statesRevision NOTIFY statesRevisionChanged)
    Q_PROPERTY(QString userId READ userId NOTIFY userIdChanged)
    Q_PROPERTY(bool userIsAdmin READ userIsAdmin NOTIFY userIdChanged)
    Q_PROPERTY(QString userName READ userName NOTIFY userIdChanged)
    Q_PROPERTY(QVariantList areas READ areas NOTIFY areasChanged)
    Q_PROPERTY(QVariantMap energyPrefs READ energyPrefs NOTIFY energyPrefsChanged)
    Q_PROPERTY(QString pendingNavigate READ pendingNavigate NOTIFY pendingNavigateChanged)
    Q_PROPERTY(QString pendingUrl READ pendingUrl NOTIFY pendingUrlChanged)
    Q_PROPERTY(QString pendingMoreInfo READ pendingMoreInfo NOTIFY pendingMoreInfoChanged)
    Q_PROPERTY(QString pendingWebPath READ pendingWebPath NOTIFY pendingWebPathChanged)
    Q_PROPERTY(bool pendingWebChromeless READ pendingWebChromeless NOTIFY pendingWebPathChanged)
    Q_PROPERTY(QString ingressSession READ ingressSession NOTIFY ingressSessionChanged)
    Q_PROPERTY(QVariantMap pendingConfirmation READ pendingConfirmation NOTIFY pendingConfirmationChanged)
    Q_PROPERTY(HassCameraStream *cameraStream READ cameraStream CONSTANT)

public:
    explicit LovelaceCoordinator(QObject *parent = nullptr);
    ~LovelaceCoordinator() override;

    void setWebsocket(HassWebsocket *socket);
    void configure(const QString &baseUrl,
                   const QString &accessToken,
                   bool ignoreSslErrors);

    bool ready() const;
    bool busy() const;
    bool connected() const;
    QString lastError() const;
    QVariantList dashboards() const;
    QVariantList switcherItems() const;
    QString currentUrlPath() const;
    QString defaultUrlPath() const;
    bool defaultsReady() const;
    bool explicitDashboard() const;
    Q_INVOKABLE bool isDefaultDashboardPath(const QString &path) const;
    Q_INVOKABLE QString normalizedUrlPath(const QString &path) const;
    Q_INVOKABLE QVariantList viewsForPath(const QString &path) const;
    Q_INVOKABLE bool pathConfigReady(const QString &path) const;
    // Home Assistant shows dashboard edit only for admins, and ?edit=1
    // enters edit mode only when the dashboard mode is "storage".
    Q_INVOKABLE bool canEditDashboard(const QString &path) const;
    QVariantMap currentConfig() const;
    QVariantList views() const;
    int currentViewIndex() const;
    QVariantMap currentView() const;
    int configsRevision() const;
    int statesRevision() const;
    QString userId() const;
    bool userIsAdmin() const;
    QString userName() const;
    QVariantList areas() const;
    QVariantMap energyPrefs() const;
    QString pendingNavigate() const;
    QString pendingUrl() const;
    QString pendingMoreInfo() const;
    QString pendingWebPath() const;
    bool pendingWebChromeless() const;
    QString ingressSession() const;
    QVariantMap pendingConfirmation() const;
    HassCameraStream *cameraStream() const;

public slots:
    // Property setters live here so QML can call them directly, not only
    // through the property write.
    void setCurrentUrlPath(const QString &path);
    void setCurrentViewIndex(int index);
    void selectSwitcherPath(const QString &path);
    // Remember a dashboard the user actually chose so a later native start
    // does not replace it with Overview.
    Q_INVOKABLE void pinDashboard(const QString &path);
    // While held, lovelace/config is not requested. The web-to-native switch
    // uses this so Overview is not built before the open dashboard is known.
    Q_INVOKABLE void beginStartupHold();
    Q_INVOKABLE void adoptStartupDashboard(const QString &path, bool explicitPath);

    void start();
    void stop();
    // Off: Home Assistant stops sending every state change. On again: states
    // are fetched once to catch up.
    void setLiveUpdates(bool live);
    void clearForLogout();
    void refresh();
    void selectViewByPath(const QString &path);

    QVariantMap entity(const QString &entityId) const;
    QString entityState(const QString &entityId) const;
    QString friendlyName(const QString &entityId, const QString &fallback = QString()) const;
    // Entity registry name only (name, else original_name), without the device prefix.
    QString entityOnlyName(const QString &entityId) const;
    // Lovelace name config: a string, {type: entity|device|area|text}, or a list of those.
    QString configuredName(const QString &entityId, const QVariant &nameConfig) const;
    QString deviceIdFor(const QString &entityId) const;
    QVariantMap entityRecord(const QString &entityId) const;
    QString entityIcon(const QString &entityId, const QString &fallback = QString()) const;
    QString domainOf(const QString &entityId) const;
    bool isOn(const QString &entityId) const;
    bool isPending(const QString &entityId) const;
    bool isToggleable(const QString &entityId) const;
    bool isAvailable(const QString &entityId) const;
    bool isEntityHidden(const QString &entityId) const;
    bool isEntityDisabled(const QString &entityId) const;
    bool entityDimmed(const QString &entityId) const;
    bool entityEntryVisible(const QVariant &entry) const;
    QVariant attribute(const QString &entityId, const QString &key) const;
    QString formatState(const QString &entityId) const;
    // Same labels as formatState, for a historical / override state string.
    QString formatStateValue(const QString &entityId, const QString &state) const;
    QString areaName(const QString &areaId) const;
    QVariantList areaEntities(const QString &areaId) const;
    QVariantList relatedEntities(const QString &entityId) const;
    QVariantList zones() const;
    // Entity ids for a map card: show_all, entities, and geo_location_sources.
    QVariantList mapCardEntities(const QVariantMap &card) const;

    bool isVisible(const QVariant &visibility) const;
    bool cardVisible(const QVariantMap &card) const;
    QVariantList filterEntities(const QVariantMap &card) const;

    void performAction(const QVariantMap &action, const QString &defaultEntityId = QString());
    void toggle(const QString &entityId);
    void callService(const QString &domain,
                     const QString &service,
                     const QVariantMap &data = QVariantMap(),
                     const QString &entityId = QString());
    void handleCardTap(const QVariantMap &card);
    void handleCardHold(const QVariantMap &card);
    void handleCardDoubleTap(const QVariantMap &card);
    void confirmPendingAction();
    void cancelPendingAction();

    void fetchHistory(const QStringList &entityIds, int hours = 24);
    void fetchHistoryRange(const QStringList &entityIds,
                           const QString &startIso,
                           const QString &endIso);
    void fetchStatistics(const QStringList &entityIds);
    void prefetchMedia(const QString &path);
    QString cachedMediaUrl(const QString &path) const;
    QString cameraPath(const QString &entityId) const;
    QString mediaPathOf(const QVariant &value) const;
    QString resolveMedia(const QString &path) const;
    void renderTemplate(const QString &templateText, const QString &key);
    QString templateValue(const QString &key) const;
    void clearPendingNavigate();
    void clearPendingUrl();
    void clearPendingMoreInfo();
    void clearPendingWebPath();
    void openWebPath(const QString &path, bool chromeless = false);
    void keepIngressSessionAlive();
    void openMoreInfo(const QString &entityId);
    void fetchEnergyPrefs();
    void fetchCalendar(const QString &entityId);
    void fetchCalendarRange(const QString &entityId,
                            const QString &start,
                            const QString &end);
    void fetchTodo(const QString &entityId);
    void setTodoItem(const QString &entityId, const QString &item, bool checked);
    void renameTodoItem(const QString &entityId, const QString &item, const QString &summary);
    void addTodoItem(const QString &entityId, const QString &summary);
    void removeTodoItem(const QString &entityId, const QString &item);
    void moveTodoItem(const QString &entityId,
                      const QString &uid,
                      const QString &previousUid = QString());
    QVariantList calendarEvents(const QString &entityId) const;
    QVariantList todoItems(const QString &entityId) const;
    // Synthetic picker id for in-app media_source browsing (HA "browser" mode).
    static QString localMediaBrowserId();
    // Media players with MediaPlayerEntityFeature.BROWSE_MEDIA (bit 17).
    Q_INVOKABLE bool mediaPlayerCanBrowse(const QString &entityId) const;
    Q_INVOKABLE QVariantList browseableMediaPlayers() const;
    Q_INVOKABLE void browseMedia(const QString &entityId,
                                 const QString &mediaContentId = QString(),
                                 const QString &mediaContentType = QString());
    // Browse Home Assistant media sources (Local / My media, Radio Browser, …).
    Q_INVOKABLE void browseMediaSource(const QString &mediaContentId = QString());
    Q_INVOKABLE void playMedia(const QString &entityId,
                               const QString &mediaContentId,
                               const QString &mediaContentType);
    // Resolve a media-source item and open it in-app (images) or via the system.
    Q_INVOKABLE void openBrowsableMedia(const QString &mediaContentId);
    // Fetch the original file (the media cache may hold a downscaled copy) into
    // Pictures/Helmsman. Answers with mediaDownloadFinished.
    Q_INVOKABLE void downloadMediaToDevice(const QString &mediaContentId,
                                           const QString &title = QString());
    Q_INVOKABLE void signFrigateStreamPath(const QString &clientId,
                                           const QString &cameraName,
                                           bool legacyPath,
                                           const QString &key);

signals:
    void readyChanged();
    void busyChanged();
    void connectedChanged();
    void lastErrorChanged();
    void dashboardsChanged();
    void switcherItemsChanged();
    void currentUrlPathChanged();
    void defaultUrlPathChanged();
    void defaultsReadyChanged();
    void explicitDashboardChanged();
    void currentConfigChanged();
    void viewsChanged();
    void currentViewIndexChanged();
    void currentViewChanged();
    void configsRevisionChanged();
    void statesRevisionChanged();
    void entityChanged(const QString &entityId);
    void userIdChanged();
    void areasChanged();
    void energyPrefsChanged();
    void pendingNavigateChanged();
    void pendingUrlChanged();
    void pendingMoreInfoChanged();
    void pendingWebPathChanged();
    void ingressSessionChanged();
    void pendingConfirmationChanged();
    void historyReady(const QString &entityId, const QVariantList &points);
    void statisticsReady(const QString &entityId, const QVariantList &points);
    void mediaCached(const QString &path, const QString &fileUrl);
    void templateReady(const QString &key, const QString &value);
    void calendarReady(const QString &entityId);
    void todoReady(const QString &entityId);
    void mediaBrowseReady(const QString &entityId,
                          const QString &mediaContentId,
                          const QVariantMap &item);
    void mediaBrowseFailed(const QString &entityId,
                           const QString &mediaContentId,
                           const QString &message);
    // fileUrl is a local file:// for images after download; http(s) otherwise.
    void mediaOpenReady(const QString &mediaContentId,
                        const QString &fileUrl,
                        const QString &mimeType);
    // savedPath is empty when the download failed.
    void mediaDownloadFinished(const QString &mediaContentId, const QString &savedPath);
    void frigateStreamPathReady(const QString &key, const QString &path);
    void frigateStreamPathFailed(const QString &key, const QString &message);

private slots:
    void onConnectionReady();
    void onConnectionFailed(const QString &message);
    void onAuthenticatedChanged();
    void onResultReceived(int id, bool success, const QVariant &result, const QVariantMap &error);
    void onEventReceived(int id, const QVariantMap &event);
    void onReplyFinished();
    void onSslErrors(const QList<QSslError> &errors);
    void onPendingTimeout();

private:
    void setBusy(bool busy);
    void setReady(bool ready);
    void setError(const QString &message);
    void subscribeAll();
    void subscribeStates();
    void requestDashboards();
    void requestPanels();
    void requestConfig();
    void requestPanelConfig(const QString &path);
    void applyProbedPanelConfig(const QString &path, bool success, const QVariant &result);
    bool isKnownDashboardPath(const QString &path) const;
    void openPanelInWebView(const QString &path, const QString &component);
    void requestIngressOpen(const QString &slug, const QString &fallbackPath);
    void finishIngressOpenIfReady();
    void requestIngressSession();
    void setIngressSession(const QString &session);
    void requestStates();
    void requestUser();
    void requestFrontendDefaults();
    void requestAreas();
    void requestEntityRegistry();
    void requestDeviceRegistry();
    void requestEntityIcons();
    void maybeRequestInitialConfig();
    void applyStates(const QVariant &result);
    void applyStatesMerge(const QVariantList &list);
    void applyStateObject(const QVariantMap &state);
    void applyStateChanged(const QVariantMap &event);
    void applyDashboards(const QVariant &result);
    void applyPanels(const QVariant &result);
    bool stampDashboardModes();
    void rebuildSwitcherItems();
    void applyConfig(const QVariant &result);
    void commitConfig(const QVariantMap &config);
    void applyGeneratedConfig();
    bool tryFallbackDashboard();
    void handleConfigFailure(const QVariantMap &error);
    void applyUser(const QVariant &result);
    void applyAreas(const QVariant &result);
    void applyEntityRegistry(const QVariant &result);
    void applyDeviceRegistry(const QVariant &result);
    QString deviceName(const QString &deviceId) const;
    QString nameFromConfig(const QString &entityId, const QVariant &nameConfig) const;
    void applyIconResources(const QString &category, const QVariant &result);
    void bumpStatesRevision();
    QStringList serviceEntityIds(const QVariantMap &data, const QString &entityId) const;
    QVariantMap optimisticEntity(const QString &entityId,
                                 const QString &service,
                                 const QVariantMap &data) const;
    bool pendingMatches(const QString &entityId, const QVariantMap &state) const;
    void beginOptimistic(int commandId,
                         const QString &service,
                         const QVariantMap &data,
                         const QStringList &entityIds);
    void overlayPending(const QString &entityId);
    void reconcilePendingStates();
    void finishPending(const QString &entityId, bool revert);
    void finishServiceCommand(int commandId, bool success);
    void clearOptimisticPending();
    QString resolvedEntityIcon(const QString &entityId) const;
    QString entityDeviceClass(const QString &entityId) const;
    QString binarySensorStateLabel(const QString &deviceClass, bool on) const;
    QString namedStateLabel(const QString &state) const;
    QString iconFromComponentResources(const QString &domain,
                                       const QString &deviceClass,
                                       const QString &state) const;
    QString iconFromEntityResources(const QString &platform,
                                    const QString &translationKey,
                                    const QString &state) const;
    QVariantList normalizeViews(const QVariantMap &config) const;
    QVariantMap decorateCard(const QVariantMap &card) const;
    QVariantList decorateCards(const QVariantList &cards) const;
    void rebuildConditionEntities();
    void collectConditionEntities(const QVariant &value);
    void collectEntitiesFromConditions(const QVariant &conditions);
    // ownerEntityId stands in for conditions that do not name an entity.
    bool evalConditions(const QVariantList &conditions, bool matchAll,
                        const QString &ownerEntityId = QString()) const;
    bool evalCondition(const QVariantMap &condition,
                       const QString &ownerEntityId = QString()) const;
    void callServiceForTarget(const QString &domain, const QString &service,
                              const QVariantMap &data, const QVariantMap &target);
    QString defaultActionType(const QString &entityId, bool icon) const;
    void attachCardConfirmation(QVariantMap *action, const QVariantMap &card) const;
    bool confirmationRequired(const QVariant &confirmation) const;
    QVariantMap buildConfirmationPrompt(const QVariant &confirmation,
                                        const QString &entityId) const;
    bool requestConfirmationIfNeeded(const QVariantMap &action, const QString &entityId);
    void clearPendingConfirmation();
    QUrl apiUrl(const QString &path) const;
    void getJson(const QString &path, const QString &kind, const QString &tag = QString());
    void getMedia(const QUrl &url, const QString &tag, int redirects = 0,
                  const QString &kind = QStringLiteral("media"));
    void failMediaOpen(const QString &path);
    void finishMediaDownload(const QString &mediaContentId, const QString &savedPath);
    QString saveMediaToPictures(const QByteArray &data, const QString &title,
                                const QByteArray &contentType) const;
    void resolveMediaSource(const QString &path);
    void postJson(const QString &path, const QJsonObject &body, const QString &kind, const QString &tag = QString());
    QString mediaCachePath(const QString &path, const QString &suffix = QString()) const;

    HassWebsocket *m_socket;
    QNetworkAccessManager *m_nam;
    HassCameraStream *m_cameraStream;
    QString m_baseUrl;
    QString m_accessToken;
    bool m_ignoreSslErrors;
    bool m_wantRunning;
    bool m_liveUpdates;
    bool m_ready;
    bool m_busy;
    bool m_statesLoaded;
    bool m_configLoaded;
    bool m_configFallbackTried;
    bool m_pendingGenerated;
    bool m_generatedConfig;
    bool m_userIsAdmin;
    int m_statesRevision;
    int m_currentViewIndex;
    int m_configsRevision;
    int m_getStatesId;
    int m_subscribeStatesId;
    int m_subscribeLovelaceId;
    int m_subscribePanelsId;
    int m_dashboardsId;
    int m_panelsId;
    int m_panelConfigId;
    int m_configId;
    int m_userIdReq;
    int m_frontendUserDataId;
    int m_frontendSystemDataId;
    int m_areasId;
    int m_entityRegistryId;
    int m_deviceRegistryId;
    int m_subscribeDevicesId;
    int m_entityComponentIconsId;
    int m_entityIconsId;
    int m_subscribeRegistryId;
    int m_energyId;
    int m_ingressAddonInfoId;
    int m_ingressSessionId;
    int m_ingressValidateId;
    QString m_lastError;
    QString m_currentUrlPath;
    QHash<QString, QVariantMap> m_configByPath;
    QHash<QString, QVariantList> m_viewsByPath;
    QString m_userId;
    QString m_userName;
    QString m_userDefaultPanel;
    QString m_systemDefaultPanel;
    bool m_initialDashboardSelected;
    bool m_defaultsReady;
    bool m_explicitDashboard;
    bool m_startupHold;
    QString m_configRequestPath;
    QString m_pendingNavigate;
    QString m_pendingUrl;
    QString m_pendingMoreInfo;
    QString m_pendingWebPath;
    bool m_pendingWebChromeless;
    QString m_ingressSession;
    QString m_pendingIngressSlug;
    QString m_pendingIngressFallback;
    QString m_pendingIngressUrl;
    QVariantMap m_pendingConfirmation;
    QVariantMap m_pendingConfirmedAction;
    QString m_pendingActionEntityId;
    QVariantList m_dashboards;
    QVariantMap m_panels;
    QVariantList m_switcherItems;
    QString m_pendingPanelPath;
    QSet<QString> m_nativePanelPaths;
    QVariantMap m_currentConfig;
    QVariantList m_views;
    QVariantList m_areas;
    QVariantMap m_energyPrefs;
    QHash<QString, QVariantMap> m_entities;
    // Entities referenced by visibility / conditional / filter rules. Only these
    // (plus pending overlays) bump statesRevision on state_changed so the whole
    // dashboard is not re-bound on every sensor tick.
    QSet<QString> m_conditionEntities;
    bool m_needsBroadStateBump;
    QHash<QString, QVariantMap> m_entityRegistry;
    QHash<QString, QVariantMap> m_devices;
    QVariantMap m_entityComponentIcons;
    QVariantMap m_entityIcons;
    QHash<QString, QString> m_mediaCache;
    QSet<QString> m_mediaPending;
    QHash<int, QString> m_frigateStreamPathRequests;
    QHash<int, QString> m_mediaSourceById;
    // media_source/resolve_media requests meant for opening (not thumbnail cache).
    QHash<int, QString> m_mediaOpenById;
    // After an open resolve downloads via getMedia, emit mediaOpenReady for these.
    QSet<QString> m_mediaOpenPending;
    // Downloads to Pictures: resolve command id -> content id, content id -> title.
    QHash<int, QString> m_mediaDownloadById;
    QHash<QString, QString> m_mediaDownloadTitles;
    QHash<QString, QString> m_templates;
    QHash<int, QString> m_templateKeys;
    QHash<QString, QVariantList> m_calendarEvents;
    QHash<QString, QVariantList> m_todoItems;
    QHash<int, QString> m_todoById;
    QHash<int, QString> m_todoRefreshById;
    struct MediaBrowseRequest {
        QString entityId;
        QString mediaContentId;
    };
    QHash<int, MediaBrowseRequest> m_mediaBrowseById;
    struct OptimisticPending {
        QVariantMap snapshot;
        QVariantMap optimistic;
        QString expectedState;
        QVariantMap expectedAttrs;
        int commandId;
        qint64 deadlineMs;
        OptimisticPending()
            : commandId(0)
            , deadlineMs(0)
        {
        }
    };
    QHash<QString, OptimisticPending> m_optimisticPending;
    QHash<int, QStringList> m_serviceCommandEntities;
    QTimer m_pendingTimer;
};

#endif
