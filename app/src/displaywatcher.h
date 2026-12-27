#ifndef DISPLAYWATCHER_H
#define DISPLAYWATCHER_H

#include <QObject>
#include <QString>
#include <QTimer>

class QDBusPendingCallWatcher;

// Follows the display state MCE reports. Turning off is only announced after a
// short delay so a quick glance does not tear down and rebuild connections;
// turning on is announced at once.
class DisplayWatcher : public QObject
{
    Q_OBJECT
public:
    explicit DisplayWatcher(QObject *parent = nullptr);

    // Stays true when MCE cannot be reached, so nothing is ever paused blindly.
    bool displayOn() const;

signals:
    void displayOnChanged();

private slots:
    void onDisplayStatus(const QString &status);
    void onInitialStatus(QDBusPendingCallWatcher *watcher);
    void onOffDelayTimeout();

private:
    QTimer m_offDelayTimer;
    bool m_displayOn;
};

#endif
