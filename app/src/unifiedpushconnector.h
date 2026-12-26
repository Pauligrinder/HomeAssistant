#ifndef UNIFIEDPUSHCONNECTOR_H
#define UNIFIEDPUSHCONNECTOR_H

#include <QDBusAbstractAdaptor>
#include <QDateTime>
#include <QObject>
#include <QString>
#include <QTimer>
#include <QVariantMap>

class QDBusPendingCallWatcher;
class QNetworkAccessManager;
class QNetworkReply;

// UnifiedPush connector (org.unifiedpush.Connector2). A distributor app such as
// Foghorn keeps the only push connection and hands messages over D-Bus, so
// Helmsman needs no connection of its own while nobody looks at it.
class UnifiedPushConnector : public QObject
{
    Q_OBJECT
public:
    explicit UnifiedPushConnector(QObject *parent = nullptr);

    bool enabled() const;
    void setEnabled(bool enabled);

    // Registers again with the stored token. Distributors answer a known token
    // at once, so this is safe on every start.
    void start();

    // Empty until the distributor has handed out an address. Secret: anyone
    // who knows it can send notifications.
    QString endpoint() const;
    QString errorCode() const;

    // True once a message sent to the current address came back through the
    // distributor. An address alone does not prove the server accepts pushes.
    bool deliveryConfirmed() const;
    // Repeats a test that got no answer, at most every ten minutes.
    void retryTest();
    // The last notification, test messages not counted.
    QDateTime lastReceived() const;

    // A distributor that is not running cannot deliver anything.
    bool distributorRunning() const;

    // Called by the D-Bus adaptor.
    void handleNewEndpoint(const QVariantMap &args);
    void handleMessage(const QVariantMap &args);
    void handleUnregistered(const QVariantMap &args);

signals:
    void enabledChanged();
    void endpointChanged();
    void errorCodeChanged();
    void deliveryConfirmedChanged();
    void lastReceivedChanged();
    void notificationReceived(const QString &title,
                              const QString &message,
                              const QVariantMap &data);

private slots:
    void onRegisterFinished(QDBusPendingCallWatcher *watcher);
    void onTestSent();
    void onTestTimeout();

private:
    void load();
    void persist() const;
    bool exportConnector();
    void withdrawConnector();
    QString findDistributor() const;
    void registerWithDistributor();
    void unregisterFromDistributor();
    void sendTest();
    void finishTest(bool delivered, const QString &errorCode);
    void setEndpoint(const QString &endpoint);
    void setErrorCode(const QString &message);

    bool m_enabled;
    bool m_exported;
    QString m_distributor;
    QString m_token;
    QString m_endpoint;
    QString m_errorCode;
    QString m_confirmedEndpoint;
    QDateTime m_lastReceived;
    QNetworkAccessManager *m_nam;
    QNetworkReply *m_testReply;
    QTimer m_testTimer;
    QString m_testId;
    bool m_testDone;
    qint64 m_testRetryAtMs;
};

class UnifiedPushAdaptor : public QDBusAbstractAdaptor
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.unifiedpush.Connector2")
public:
    explicit UnifiedPushAdaptor(UnifiedPushConnector *connector);

public slots:
    // Method names are fixed by the UnifiedPush specification.
    QVariantMap NewEndpoint(const QVariantMap &args);
    QVariantMap Message(const QVariantMap &args);
    QVariantMap Unregistered(const QVariantMap &args);

private:
    UnifiedPushConnector *m_connector;
};

#endif
