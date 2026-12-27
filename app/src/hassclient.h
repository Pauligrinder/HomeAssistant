#ifndef HASSCLIENT_H
#define HASSCLIENT_H

#include <QObject>
#include <QString>
#include <QUrl>
#include <QVariantMap>
#include <QVariantList>
#include <QJsonObject>
#include <QDateTime>
#include <QSslError>
#include <QList>
#include <QUrlQuery>
#include <QTimer>

#include "sensorcoordinator.h"
#include "widgetcoordinator.h"
#include "lovelacecoordinator.h"

class QNetworkAccessManager;
class QNetworkReply;
class QNetworkRequest;
class HassPushChannel;
class DisplayWatcher;
class HassWebsocket;
class UnifiedPushConnector;
class LovelaceCoordinator;

class HassClient : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString appVersion READ appVersion CONSTANT)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged)
    Q_PROPERTY(bool loggedIn READ loggedIn NOTIFY loggedInChanged)
    Q_PROPERTY(bool needsOtp READ needsOtp NOTIFY needsOtpChanged)
    Q_PROPERTY(QString errorMessage READ errorMessage NOTIFY errorMessageChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY statusTextChanged)
    Q_PROPERTY(QString host READ host WRITE setHost NOTIFY hostChanged)
    Q_PROPERTY(int port READ port WRITE setPort NOTIFY portChanged)
    Q_PROPERTY(bool useSsl READ useSsl WRITE setUseSsl NOTIFY useSslChanged)
    Q_PROPERTY(bool ignoreSslErrors READ ignoreSslErrors WRITE setIgnoreSslErrors NOTIFY ignoreSslErrorsChanged)
    Q_PROPERTY(QString username READ username NOTIFY usernameChanged)
    Q_PROPERTY(QString instanceName READ instanceName NOTIFY instanceNameChanged)
    Q_PROPERTY(QString haVersion READ haVersion NOTIFY haVersionChanged)
    Q_PROPERTY(QString otpHint READ otpHint NOTIFY otpHintChanged)
    Q_PROPERTY(QString baseUrl READ baseUrl NOTIFY baseUrlChanged)
    Q_PROPERTY(QString accessToken READ accessToken NOTIFY accessTokenChanged)
    Q_PROPERTY(QString refreshToken READ refreshToken NOTIFY refreshTokenChanged)
    Q_PROPERTY(QString authClientId READ authClientId CONSTANT)
    Q_PROPERTY(qint64 accessExpiresAtMs READ accessExpiresAtMs NOTIFY accessExpiresAtChanged)
    Q_PROPERTY(bool restoringSession READ restoringSession NOTIFY restoringSessionChanged)
    Q_PROPERTY(bool testingConnection READ testingConnection NOTIFY testingConnectionChanged)
    Q_PROPERTY(QString internalUrl READ internalUrl WRITE setInternalUrl NOTIFY internalUrlChanged)
    Q_PROPERTY(QString externalUrl READ externalUrl WRITE setExternalUrl NOTIFY externalUrlChanged)
    Q_PROPERTY(QString homeWifiSsid READ homeWifiSsid WRITE setHomeWifiSsid NOTIFY homeWifiSsidChanged)
    Q_PROPERTY(QString currentWifiSsid READ currentWifiSsid NOTIFY currentWifiSsidChanged)
    Q_PROPERTY(bool usingInternalUrl READ usingInternalUrl NOTIFY usingInternalUrlChanged)
    Q_PROPERTY(QString webhookId READ webhookId NOTIFY webhookIdChanged)
    Q_PROPERTY(QString deviceName READ deviceName NOTIFY deviceNameChanged)
    Q_PROPERTY(bool mobileAppRegistered READ mobileAppRegistered NOTIFY mobileAppRegisteredChanged)
    Q_PROPERTY(bool pushConnected READ pushConnected NOTIFY pushConnectedChanged)
    Q_PROPERTY(SensorCoordinator *sensors READ sensors CONSTANT)
    Q_PROPERTY(WidgetCoordinator *widget READ widget CONSTANT)
    Q_PROPERTY(LovelaceCoordinator *lovelace READ lovelace CONSTANT)
    Q_PROPERTY(bool coverNotificationsEnabled READ coverNotificationsEnabled WRITE setCoverNotificationsEnabled NOTIFY coverNotificationsEnabledChanged)
    Q_PROPERTY(bool unifiedPushEnabled READ unifiedPushEnabled WRITE setUnifiedPushEnabled NOTIFY unifiedPushEnabledChanged)
    // ready: a test message came back, but nothing from Home Assistant yet.
    // off | waiting | ready | active | no_distributor | refused | not_delivered | failed
    Q_PROPERTY(QString unifiedPushState READ unifiedPushState NOTIFY unifiedPushStateChanged)
    // Host name only: the full address is a secret.
    Q_PROPERTY(QString unifiedPushServer READ unifiedPushServer NOTIFY unifiedPushStateChanged)
    Q_PROPERTY(QDateTime unifiedPushLastReceived READ unifiedPushLastReceived NOTIFY unifiedPushStateChanged)
    Q_PROPERTY(bool nativeDashboardEnabled READ nativeDashboardEnabled WRITE setNativeDashboardEnabled NOTIFY nativeDashboardEnabledChanged)
    // When true, NativeHomePage shows a pulley item to flip native/web mode.
    Q_PROPERTY(bool dashboardModeToggleEnabled READ dashboardModeToggleEnabled WRITE setDashboardModeToggleEnabled NOTIFY dashboardModeToggleEnabledChanged)
    // How much the entity page shows inline: 0 minimal, 1 some, 2 a bit more, 3 everything.
    Q_PROPERTY(int detailsLevel READ detailsLevel WRITE setDetailsLevel NOTIFY detailsLevelChanged)
    Q_PROPERTY(QString webViewEngine READ webViewEngine WRITE setWebViewEngine NOTIFY webViewEngineChanged)
    Q_PROPERTY(QString webViewEngineActive READ webViewEngineActive CONSTANT)
    Q_PROPERTY(QVariantList availableWebViewEngines READ availableWebViewEngines NOTIFY availableWebViewEnginesChanged)
    // Empty = follow system locale. "en" = English source (no catalog).
    Q_PROPERTY(QString uiLanguage READ uiLanguage WRITE setUiLanguage NOTIFY uiLanguageChanged)
    Q_PROPERTY(QVariantList availableUiLanguages READ availableUiLanguages NOTIFY availableUiLanguagesChanged)

public:
    explicit HassClient(QObject *parent = nullptr);
    ~HassClient() override;

    QString appVersion() const;
    bool busy() const;
    bool connected() const;
    bool loggedIn() const;
    bool needsOtp() const;
    QString errorMessage() const;
    QString statusText() const;
    QString host() const;
    int port() const;
    bool useSsl() const;
    bool ignoreSslErrors() const;
    QString username() const;
    QString instanceName() const;
    QString haVersion() const;
    QString otpHint() const;
    QString baseUrl() const;
    QString accessToken() const;
    QString refreshToken() const;
    QString authClientId() const;
    qint64 accessExpiresAtMs() const;
    bool restoringSession() const;
    bool testingConnection() const;
    QString internalUrl() const;
    QString externalUrl() const;
    QString homeWifiSsid() const;
    QString currentWifiSsid() const;
    // Tri-state presence on the configured home Wi-Fi: 1 = on it,
    // 0 = confirmed off it, -1 = unknown.
    int homeWifiPresence() const;
    bool usingInternalUrl() const;
    QString webhookId() const;
    QString deviceName() const;
    bool mobileAppRegistered() const;
    bool pushConnected() const;
    Q_INVOKABLE QString dashboardSnapshotPath(const QString &key) const;
    SensorCoordinator *sensors() const;
    WidgetCoordinator *widget() const;
    LovelaceCoordinator *lovelace() const;
    bool coverNotificationsEnabled() const;
    bool unifiedPushEnabled() const;
    QString unifiedPushState() const;
    QString unifiedPushServer() const;
    QDateTime unifiedPushLastReceived() const;
    bool nativeDashboardEnabled() const;
    bool dashboardModeToggleEnabled() const;
    int detailsLevel() const;
    QString webViewEngine() const;
    QString webViewEngineActive() const;
    QVariantList availableWebViewEngines() const;
    QString uiLanguage() const;
    QVariantList availableUiLanguages() const;
    static bool next153ModuleInstalled();
    static bool atlanticModuleInstalled();
    static bool preloadWebViewEmbed();
    // Effective catalog tag for main(): explicit Settings override, else last
    // known Home Assistant profile language, else empty (phone locale).
    static QString preferredUiLanguage();
    static QString languageDisplayName(const QString &code);
    static QVariantList buildAvailableUiLanguages();

    void setHost(const QString &host);
    void setPort(int port);
    void setUseSsl(bool useSsl);
    void setIgnoreSslErrors(bool ignore);
    void setInternalUrl(const QString &url);
    void setExternalUrl(const QString &url);
    void setHomeWifiSsid(const QString &ssid);
    void setCoverNotificationsEnabled(bool enabled);
    void setUnifiedPushEnabled(bool enabled);
    void setNativeDashboardEnabled(bool enabled);
    void setDashboardModeToggleEnabled(bool enabled);
    void setDetailsLevel(int level);
    void setWebViewEngine(const QString &engine);
    void setUiLanguage(const QString &language);

public slots:
    void restoreSession();
    void cancelRestore();
    void testEndpoint(const QString &endpoint, bool ignoreSslErrors);
    void connectToInstance(const QString &endpoint, bool useSsl, bool ignoreSslErrors);
    void connectToConfiguredInstance();
    void login(const QString &username, const QString &password);
    void submitOtp(const QString &code);
    void logout();
    // Wipe tokens and mobile_app credentials without calling /auth/revoke
    // (for ConnectionPage "clear saved session" when HA already deleted us).
    void clearSavedSession();
    void saveConnectionSettings(const QString &internalUrl,
                                const QString &externalUrl,
                                const QString &homeWifiSsid,
                                bool ignoreSslErrors);
    void updateNetworkState(bool wifiReady, bool wifiConnected, const QString &ssid);
    void applyEndpointNow();
    void refreshAccessToken();
    Q_INVOKABLE void rememberDashboardSnapshot(const QString &baseUrl, const QString &key);
    Q_INVOKABLE bool dashboardSnapshotMatches(const QString &baseUrl, const QString &key) const;
    void clearDashboardSnapshot();
    void notifyAppForegrounded();
    void notifyDashboardReady();
    void refreshWebViewEngines();
    void restartApp();
    QVariantMap readLocalImage(const QString &path) const;

signals:
    void busyChanged();
    void connectedChanged();
    void loggedInChanged();
    void needsOtpChanged();
    void errorMessageChanged();
    void statusTextChanged();
    void hostChanged();
    void portChanged();
    void useSslChanged();
    void ignoreSslErrorsChanged();
    void usernameChanged();
    void instanceNameChanged();
    void haVersionChanged();
    void otpHintChanged();
    void baseUrlChanged();
    void accessTokenChanged();
    void refreshTokenChanged();
    void accessExpiresAtChanged();
    void restoringSessionChanged();
    void testingConnectionChanged();
    void internalUrlChanged();
    void externalUrlChanged();
    void homeWifiSsidChanged();
    void currentWifiSsidChanged();
    void usingInternalUrlChanged();
    void webhookIdChanged();
    void deviceNameChanged();
    void mobileAppRegisteredChanged();
    void pushConnectedChanged();
    void restoreFinished(bool loggedIn);
    void connectionTestFinished(const QString &endpoint, bool success, const QString &message);
    void connectionSucceeded();
    void loginSucceeded();
    void otpRequired();
    void loginFailed(const QString &message);
    void coverNotificationsEnabledChanged();
    void unifiedPushEnabledChanged();
    void unifiedPushStateChanged();
    void nativeDashboardEnabledChanged();
    void dashboardModeToggleEnabledChanged();
    void detailsLevelChanged();
    void webViewEngineChanged();
    void availableWebViewEnginesChanged();
    void uiLanguageChanged();
    void availableUiLanguagesChanged();
    void notificationReceived(const QString &title,
                              const QString &message,
                              const QVariantMap &data);

private slots:
    void onReplyFinished();
    void onTestReplyFinished();
    void onSslErrors(QNetworkReply *reply, const QList<QSslError> &errors);
    void onPushConnectedChanged();
    void onWebsocketAuthenticatedChanged();
    void onWebsocketResult(int id, bool success, const QVariant &result, const QVariantMap &error);
    void onAccessTokenStale();
    void onPushAuthenticationFailed(const QString &message);
    void onPushWebhookNotFound();
    void onTokenRefreshTimeout();
    void onPushNotificationReceived(const QString &title,
                                    const QString &message,
                                    const QVariantMap &data);
    void onEndpointDebounceTimeout();
    void onSensorStartTimeout();
    void onWidgetStartTimeout();
    void onDiagHeartbeatTimeout();
    void onMobileAppDeleted();
    void onUnifiedPushEndpointChanged();
    void onUnifiedPushStatusChanged();
    void onUnifiedPushNotification(const QString &title,
                                   const QString &message,
                                   const QVariantMap &data);
    void onPushRegistrationFinished();
    void updateRealtimePause();
    void configureWidget();
    void configureRealtime();
    void configureSensors();
    void syncLovelaceRunning();
    void syncWidgetRunning();
    void onLovelaceEntityChanged(const QString &entityId);
    void syncZonesFromLovelace();

private:
    enum RequestKind {
        RequestNone,
        RequestProviders,
        RequestStartFlow,
        RequestSubmitFlow,
        RequestToken,
        RequestRefresh,
        RequestConfig,
        RequestRevoke,
        RequestMobileRegister
    };

    enum NetworkState {
        NetworkUnknown,  // ConnMan has not reported yet
        NetworkNoWifi,   // mobile data or no connectivity at all
        NetworkWifi
    };

    void setBusy(bool busy);
    void setError(const QString &message);
    void clearError();
    void setStatus(const QString &text);
    void setConnected(bool connected);
    void setLoggedIn(bool loggedIn);
    void setNeedsOtp(bool needsOtp);
    void setRestoringSession(bool restoring);

    bool parseEndpoint(const QString &endpoint, QString *error);
    void rebuildBaseUrl();
    void persistConnectionSettings();
    void setUsingInternalUrl(bool usingInternal);
    QUrl apiUrl(const QString &path) const;
    QString clientId() const;

    void get(const QString &path, RequestKind kind);
    void postJson(const QString &path, const QJsonObject &body, RequestKind kind);
    void postForm(const QString &path, const QUrlQuery &form, RequestKind kind, bool busy = true);
    void watch(QNetworkReply *reply, RequestKind kind, bool busy = true);

    void handleProviders(const QByteArray &data);
    void handleFlowStep(const QByteArray &data);
    void handleToken(const QByteArray &data, bool fromRefresh);
    void handleConfig(const QByteArray &data);
    void handleMobileRegistration(const QByteArray &data);
    void startLoginFlow();
    void submitFlow(const QJsonObject &fields);
    void exchangeCode(const QString &code);
    void fetchConfig();
    void ensureDeviceId();
    void ensureDeviceName();
    void ensureMobileAppRegistration();
    void registerMobileApp();
    QJsonObject registrationDetails() const;
    // Tell Home Assistant where to send notifications while no socket is open.
    void syncPushRegistration();
    bool pushRegistered() const;
    bool notificationsWithoutSocket() const;
    void applyRealtimePause();
    void startPushChannel();
    void stopPushChannel();
    void requestHaProfileLanguage();
    void applyHaProfileLanguage(const QString &raw);
    void clearMobileRegistration();
    void clearSessionCredentials(bool rotateDeviceId);
    bool isDefinitiveAuthFailure(int status, const QByteArray &body) const;
    void scheduleSensorStart(int delayMs);
    void startSensors();
    void stopSensors();
    void scheduleWidgetStart(int delayMs);
    void startWidget();
    void stopWidget();
    void loadSession();
    void persistSession();
    void clearPersistedTokens();
    void applyTokens(const QVariantMap &obj, bool keepRefreshIfMissing);
    void reconnectPushAfterEndpointChange();
    void commitNetworkState();
    bool selectEndpointForNetwork();
    void scheduleTokenRefresh();
    bool startQuietTokenRefresh();
    bool accessTokenStillFresh(int minSecondsLeft = 120) const;

    QNetworkAccessManager *m_nam;
    HassWebsocket *m_websocket;
    HassPushChannel *m_pushChannel;
    LovelaceCoordinator *m_lovelace;
    SensorCoordinator *m_sensors;
    WidgetCoordinator *m_widget;
    DisplayWatcher *m_display;
    UnifiedPushConnector *m_unifiedPush;
    RequestKind m_pendingKind;
    QNetworkReply *m_pendingReply;
    QTimer m_endpointDebounceTimer;
    QTimer m_tokenRefreshTimer;
    QTimer m_sensorStartTimer;
    QTimer m_widgetStartTimer;
    QTimer m_diagTimer;

    bool m_busy;
    bool m_connected;
    bool m_loggedIn;
    bool m_needsOtp;
    bool m_useSsl;
    bool m_ignoreSslErrors;
    bool m_usingInternalUrl;
    bool m_restoringSession;
    bool m_testingConnection;
    bool m_testIgnoreSslErrors;
    bool m_pendingPushAfterRefresh;
    bool m_realtimePaused;
    bool m_socketPaused;
    bool m_coverNotificationsEnabled;
    bool m_nativeDashboardEnabled;
    bool m_dashboardModeToggleEnabled;
    int m_detailsLevel;
    bool m_mobileRegisterInFlight;
    QString m_webViewEngine;
    QString m_webViewEngineActive;
    QVariantList m_availableWebViewEngines;
    QString m_uiLanguage;
    QString m_haProfileLanguage;
    QVariantList m_availableUiLanguages;
    int m_haLanguageReqId;
    NetworkState m_networkState;
    NetworkState m_pendingNetworkState;
    bool m_networkResolved;
    int m_pushAuthRetries;
    int m_pushRefreshFailures;
    int m_port;
    QNetworkReply *m_testReply;
    QNetworkReply *m_pushRegistrationReply;
    qint64 m_pushRegistrationRetryAtMs;
    QString m_testEndpoint;
    QString m_host;
    QString m_baseUrl;
    QString m_internalUrl;
    QString m_externalUrl;
    QString m_homeWifiSsid;
    QString m_currentWifiSsid;
    QString m_pendingWifiSsid;
    QString m_errorMessage;
    QString m_statusText;
    QString m_username;
    QString m_instanceName;
    QString m_haVersion;
    QString m_otpHint;
    QString m_flowId;
    QString m_authCode;
    QString m_accessToken;
    QString m_refreshToken;
    QString m_authClientId;
    QDateTime m_accessExpiresAt;
    QString m_providerType;
    QVariant m_providerId;
    QString m_deviceId;
    QString m_deviceName;
    QString m_webhookId;
    QString m_webhookSecret;
    QString m_cloudhookUrl;
    QString m_remoteUiUrl;
    // The push address Home Assistant last confirmed, and for which webhook.
    QString m_haPushUrl;
    QString m_haPushWebhook;
};

#endif
