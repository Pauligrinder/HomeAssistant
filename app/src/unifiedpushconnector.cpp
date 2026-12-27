#include "unifiedpushconnector.h"
#include "appsettings.h"

#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusReply>
#include <QDebug>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QSettings>
#include <QStringList>
#include <QUrl>
#include <QUuid>

namespace {

const char *kConnectorService = "org.unifiedpush.Connector.helmsman";
const char *kConnectorPath = "/org/unifiedpush/Connector";
const char *kDistributorPrefix = "org.unifiedpush.Distributor.";
const char *kDistributorPath = "/org/unifiedpush/Distributor";
const char *kDistributorInterface = "org.unifiedpush.Distributor2";
// Longer than the distributor's own wait for its push server.
const int kRegisterTimeoutMs = 25000;
const int kTestDeliveryMs = 60 * 1000;
const qint64 kTestRetryMs = 10 * 60 * 1000;
const char *kTestKey = "helmsman_test";

QDBusMessage distributorCall(const QString &service, const char *method)
{
    return QDBusMessage::createMethodCall(service,
                                          QLatin1String(kDistributorPath),
                                          QLatin1String(kDistributorInterface),
                                          QLatin1String(method));
}

} // namespace

UnifiedPushConnector::UnifiedPushConnector(QObject *parent)
    : QObject(parent)
    , m_enabled(false)
    , m_exported(false)
    , m_nam(new QNetworkAccessManager(this))
    , m_testReply(nullptr)
    , m_testDone(false)
    , m_testRetryAtMs(0)
{
    m_testTimer.setSingleShot(true);
    m_testTimer.setInterval(kTestDeliveryMs);
    connect(&m_testTimer, SIGNAL(timeout()), this, SLOT(onTestTimeout()));
    new UnifiedPushAdaptor(this);
    load();
}

bool UnifiedPushConnector::enabled() const { return m_enabled; }
QString UnifiedPushConnector::endpoint() const { return m_endpoint; }
QString UnifiedPushConnector::errorCode() const { return m_errorCode; }
QDateTime UnifiedPushConnector::lastReceived() const { return m_lastReceived; }

bool UnifiedPushConnector::deliveryConfirmed() const
{
    return !m_endpoint.isEmpty() && m_confirmedEndpoint == m_endpoint;
}

void UnifiedPushConnector::load()
{
    QSettings settings(AppSettings::filePath(), QSettings::IniFormat);
    settings.beginGroup(QStringLiteral("unifiedPush"));
    m_enabled = settings.value(QStringLiteral("enabled"), false).toBool();
    m_distributor = settings.value(QStringLiteral("distributor")).toString();
    m_token = settings.value(QStringLiteral("token")).toString();
    m_endpoint = settings.value(QStringLiteral("endpoint")).toString();
    m_confirmedEndpoint = settings.value(QStringLiteral("confirmedEndpoint")).toString();
    m_lastReceived = settings.value(QStringLiteral("lastReceived")).toDateTime();
    settings.endGroup();
}

void UnifiedPushConnector::persist() const
{
    QSettings settings(AppSettings::filePath(), QSettings::IniFormat);
    settings.beginGroup(QStringLiteral("unifiedPush"));
    settings.setValue(QStringLiteral("enabled"), m_enabled);
    settings.setValue(QStringLiteral("distributor"), m_distributor);
    settings.setValue(QStringLiteral("token"), m_token);
    settings.setValue(QStringLiteral("endpoint"), m_endpoint);
    settings.setValue(QStringLiteral("confirmedEndpoint"), m_confirmedEndpoint);
    settings.setValue(QStringLiteral("lastReceived"), m_lastReceived);
    settings.endGroup();
    // The distributor calls back before Register returns, so the token has to
    // be on disk by then.
    settings.sync();
}

void UnifiedPushConnector::setEnabled(bool enabled)
{
    if (m_enabled == enabled)
        return;
    m_enabled = enabled;
    if (enabled) {
        persist();
        start();
    } else {
        unregisterFromDistributor();
        withdrawConnector();
        m_token.clear();
        m_distributor.clear();
        m_confirmedEndpoint.clear();
        m_lastReceived = QDateTime();
        setErrorCode(QString());
        setEndpoint(QString());
        persist();
    }
    emit enabledChanged();
}

void UnifiedPushConnector::start()
{
    if (!m_enabled)
        return;
    if (!exportConnector()) {
        setErrorCode(QStringLiteral("no_bus_name"));
        return;
    }
    registerWithDistributor();
}

bool UnifiedPushConnector::exportConnector()
{
    if (m_exported)
        return true;
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.registerObject(QLatin1String(kConnectorPath), this,
                            QDBusConnection::ExportAdaptors)) {
        qWarning() << "Helmsman unifiedpush: could not export the connector object";
        return false;
    }
    if (!bus.registerService(QLatin1String(kConnectorService))) {
        qWarning() << "Helmsman unifiedpush: could not claim" << kConnectorService
                   << bus.lastError().message();
        bus.unregisterObject(QLatin1String(kConnectorPath));
        return false;
    }
    m_exported = true;
    return true;
}

void UnifiedPushConnector::withdrawConnector()
{
    if (!m_exported)
        return;
    QDBusConnection bus = QDBusConnection::sessionBus();
    bus.unregisterService(QLatin1String(kConnectorService));
    bus.unregisterObject(QLatin1String(kConnectorPath));
    m_exported = false;
}

QString UnifiedPushConnector::findDistributor() const
{
    QDBusConnection bus = QDBusConnection::sessionBus();
    QStringList names = bus.interface()->registeredServiceNames().value();
    const QDBusReply<QStringList> activatable =
            bus.interface()->call(QStringLiteral("ListActivatableNames"));
    if (activatable.isValid())
        names += activatable.value();
    // Stay with the one that holds our registration when it is still there.
    if (!m_distributor.isEmpty() && names.contains(m_distributor))
        return m_distributor;
    for (const QString &name : names) {
        if (name.startsWith(QLatin1String(kDistributorPrefix)))
            return name;
    }
    return QString();
}

bool UnifiedPushConnector::distributorRunning() const
{
    if (m_distributor.isEmpty())
        return false;
    return QDBusConnection::sessionBus().interface()->isServiceRegistered(m_distributor);
}

void UnifiedPushConnector::registerWithDistributor()
{
    const QString distributor = findDistributor();
    if (distributor.isEmpty()) {
        qWarning() << "Helmsman unifiedpush: no distributor installed";
        setErrorCode(QStringLiteral("no_distributor"));
        return;
    }
    if (m_token.isEmpty() || m_distributor != distributor) {
        if (m_token.isEmpty())
            m_token = QUuid::createUuid().toString().mid(1, 36);
        m_distributor = distributor;
        persist();
    }

    QVariantMap args;
    args.insert(QStringLiteral("service"), QLatin1String(kConnectorService));
    args.insert(QStringLiteral("token"), m_token);
    args.insert(QStringLiteral("description"), QStringLiteral("Helmsman"));
    QDBusMessage call = distributorCall(distributor, "Register");
    call << args;
    QDBusPendingCallWatcher *watcher = new QDBusPendingCallWatcher(
                QDBusConnection::sessionBus().asyncCall(call, kRegisterTimeoutMs), this);
    watcher->setProperty("token", m_token);
    connect(watcher, SIGNAL(finished(QDBusPendingCallWatcher*)),
            this, SLOT(onRegisterFinished(QDBusPendingCallWatcher*)));
}

void UnifiedPushConnector::onRegisterFinished(QDBusPendingCallWatcher *watcher)
{
    const QDBusPendingReply<QVariantMap> reply = *watcher;
    const QString token = watcher->property("token").toString();
    watcher->deleteLater();
    // Turned off, or off and on again, while the call was under way.
    if (!m_enabled || token != m_token)
        return;
    if (reply.isError()) {
        qWarning() << "Helmsman unifiedpush: register failed" << reply.error().message();
        setErrorCode(QStringLiteral("register_failed"));
        return;
    }
    const QVariantMap result = reply.value();
    if (result.value(QStringLiteral("success")).toString()
            != QLatin1String("REGISTRATION_SUCCEEDED")) {
        qWarning() << "Helmsman unifiedpush: register refused"
                   << result.value(QStringLiteral("reason")).toString();
        setErrorCode(QStringLiteral("register_failed"));
        return;
    }
    qWarning() << "Helmsman unifiedpush: registered with" << m_distributor;
    setErrorCode(QString());
    sendTest();
}

void UnifiedPushConnector::retryTest()
{
    if (m_testDone || !m_enabled || !m_exported)
        return;
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    if (now < m_testRetryAtMs && m_testRetryAtMs - now <= kTestRetryMs)
        return;
    sendTest();
}

// Takes the same way in as Home Assistant: a plain POST without a login.
void UnifiedPushConnector::sendTest()
{
    if (m_endpoint.isEmpty() || m_testReply || m_testTimer.isActive())
        return;
    m_testDone = false;
    m_testRetryAtMs = QDateTime::currentMSecsSinceEpoch() + kTestRetryMs;
    m_testId = QUuid::createUuid().toString().mid(1, 36);
    QJsonObject body;
    body.insert(QLatin1String(kTestKey), m_testId);
    QNetworkRequest request((QUrl(m_endpoint)));
    request.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    m_testReply = m_nam->post(request, QJsonDocument(body).toJson(QJsonDocument::Compact));
    m_testReply->setProperty("endpoint", m_endpoint);
    QTimer::singleShot(30 * 1000, m_testReply, SLOT(abort()));
    connect(m_testReply, SIGNAL(finished()), this, SLOT(onTestSent()));
}

void UnifiedPushConnector::onTestSent()
{
    QNetworkReply *reply = m_testReply;
    if (!reply)
        return;
    m_testReply = nullptr;
    reply->deleteLater();
    if (!m_enabled || m_testDone)
        return;
    if (reply->property("endpoint").toString() != m_endpoint) {
        sendTest();
        return;
    }
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    if (status >= 200 && status < 300) {
        m_testTimer.start();
        return;
    }
    qWarning() << "Helmsman unifiedpush: test message not accepted, HTTP" << status
               << reply->error();
    // Offline or a busy server says nothing about the address; try again later.
    if (status >= 400 && status < 500 && status != 408 && status != 429)
        finishTest(false, QStringLiteral("refused"));
}

void UnifiedPushConnector::onTestTimeout()
{
    qWarning() << "Helmsman unifiedpush: test message did not come back";
    finishTest(false, QStringLiteral("not_delivered"));
}

void UnifiedPushConnector::finishTest(bool delivered, const QString &errorCode)
{
    // A failed test is repeated, so a fixed server is noticed without a restart.
    m_testDone = delivered;
    m_testTimer.stop();
    const QString confirmed = delivered ? m_endpoint : QString();
    setErrorCode(errorCode);
    if (m_confirmedEndpoint == confirmed)
        return;
    m_confirmedEndpoint = confirmed;
    persist();
    emit deliveryConfirmedChanged();
}

void UnifiedPushConnector::unregisterFromDistributor()
{
    if (m_distributor.isEmpty() || m_token.isEmpty())
        return;
    QVariantMap args;
    args.insert(QStringLiteral("token"), m_token);
    QDBusMessage call = distributorCall(m_distributor, "Unregister");
    call << args;
    QDBusConnection::sessionBus().asyncCall(call);
}

void UnifiedPushConnector::handleNewEndpoint(const QVariantMap &args)
{
    if (!m_enabled || args.value(QStringLiteral("token")).toString() != m_token)
        return;
    const QString endpoint = args.value(QStringLiteral("endpoint")).toString();
    const QUrl url(endpoint);
    if (!url.isValid() || url.host().isEmpty()) {
        qWarning() << "Helmsman unifiedpush: distributor sent an unusable endpoint";
        return;
    }
    qWarning() << "Helmsman unifiedpush: endpoint received from" << m_distributor
               << "server=" << url.host();
    setErrorCode(QString());
    setEndpoint(endpoint);
}

void UnifiedPushConnector::handleMessage(const QVariantMap &args)
{
    if (!m_enabled || args.value(QStringLiteral("token")).toString() != m_token)
        return;
    const QByteArray payload = args.value(QStringLiteral("message")).toByteArray();
    const QJsonDocument doc = QJsonDocument::fromJson(payload);
    if (!doc.isObject()) {
        qWarning() << "Helmsman unifiedpush: ignoring a push that is not JSON, bytes="
                   << payload.size();
        return;
    }
    const QJsonObject obj = doc.object();
    if (obj.contains(QLatin1String(kTestKey))) {
        // An older test can still arrive late; only the latest one counts.
        if (obj.value(QLatin1String(kTestKey)).toString() == m_testId) {
            qWarning() << "Helmsman unifiedpush: test message came back";
            finishTest(true, QString());
        }
        return;
    }
    // Same body Home Assistant sends to its own push relays.
    QString title = obj.value(QStringLiteral("title")).toString();
    if (title.isEmpty())
        title = QStringLiteral("Home Assistant");
    qWarning() << "Helmsman unifiedpush: push received bytes=" << payload.size();
    m_lastReceived = QDateTime::currentDateTime();
    persist();
    emit lastReceivedChanged();
    emit notificationReceived(title,
                              obj.value(QStringLiteral("message")).toString(),
                              obj.value(QStringLiteral("data")).toObject().toVariantMap());
}

void UnifiedPushConnector::handleUnregistered(const QVariantMap &args)
{
    if (!m_enabled || args.value(QStringLiteral("token")).toString() != m_token)
        return;
    qWarning() << "Helmsman unifiedpush: distributor dropped the registration";
    // The next start asks for a new address.
    m_token.clear();
    setErrorCode(QStringLiteral("unregistered"));
    setEndpoint(QString());
    persist();
}

void UnifiedPushConnector::setEndpoint(const QString &endpoint)
{
    if (m_endpoint == endpoint)
        return;
    m_endpoint = endpoint;
    // Says nothing about the new address.
    m_lastReceived = QDateTime();
    persist();
    emit endpointChanged();
}

void UnifiedPushConnector::setErrorCode(const QString &message)
{
    if (m_errorCode == message)
        return;
    m_errorCode = message;
    emit errorCodeChanged();
}

UnifiedPushAdaptor::UnifiedPushAdaptor(UnifiedPushConnector *connector)
    : QDBusAbstractAdaptor(connector)
    , m_connector(connector)
{
}

QVariantMap UnifiedPushAdaptor::NewEndpoint(const QVariantMap &args)
{
    m_connector->handleNewEndpoint(args);
    return QVariantMap();
}

QVariantMap UnifiedPushAdaptor::Message(const QVariantMap &args)
{
    m_connector->handleMessage(args);
    return QVariantMap();
}

QVariantMap UnifiedPushAdaptor::Unregistered(const QVariantMap &args)
{
    m_connector->handleUnregistered(args);
    return QVariantMap();
}
