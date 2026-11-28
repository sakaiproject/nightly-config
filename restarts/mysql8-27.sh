#!/usr/bin/zsh

# Jenkins variables
#  CLEAR_DB - (1/0)
#
# Sakai runs as the systemd unit sakai27-mysql8.service under the sakai user, not as a
# child of Jenkins, so a Jenkins restart no longer kills it and the BUILD_ID
# ProcessTreeKiller workaround is not needed.
#
# The instance files belong to sakai, so everything that writes there goes through
# sudo. Jenkins only reads the properties files (group jenkins, mode 0640) so
# bin/common.sh can still be sourced to get the database settings.

INSTANCE=sakai27-mysql8
SERVICE=${INSTANCE}.service
CATALINA_BASE=/var/${INSTANCE}

as_sakai() { sudo -u sakai "$@" }
install_sakai() { sudo install -o sakai -g sakai -m "$1" "$2" "$3" }

install_sakai 0640 catalina.properties ${CATALINA_BASE}/conf/catalina.properties
install_sakai 0640 context.xml ${CATALINA_BASE}/conf/context.xml
install_sakai 0755 setenv.sh ${CATALINA_BASE}/bin/setenv.sh
sudo install -o sakai -g jenkins -m 0640 27.properties ${CATALINA_BASE}/sakai/sakai.properties
cd ${CATALINA_BASE}
source bin/common.sh

DBSCRIPT="${WORKSPACE}/27-mysql.sql"
DBHOST=$(echo $PROPERTIES["url@javax.sql.BaseDataSource"] | $GREP_CMD -oP '(?<=:\/\/).+(?=:)')
DBNAME=$(echo $PROPERTIES["url@javax.sql.BaseDataSource"] | $GREP_CMD -oP '(?<=\/)\w+(?=\?)')
DBUSER=$PROPERTIES["username@javax.sql.BaseDataSource"]
DBPASS=$PROPERTIES["password@javax.sql.BaseDataSource"]

# systemctl stop waits until Tomcat has stopped; the unit's ExecStop forces it after 60s
sudo systemctl stop ${SERVICE} || true

#Only run this between 0 and 4AM
typeset -i chour=10#`/bin/date +"%H"`
typeset -i cday=10#`/bin/date +"%u"`

typeset -i shour=0
typeset -i ehour=4
typeset -i cleardb=${CLEAR_DB:-0}

echo "Current hour is ${chour}. Current day is ${cday}"

if (( ${cleardb} != 1 && (${chour} >= ${shour}) && (${chour} <= ${ehour}) )); then
	cleardb=1
fi

if (( ${cleardb} == 1 )); then
    echo "Clearing database and assets"
    as_sakai bin/clean-db.sh
fi

if [ -s /tmp/sakai27x.tar.gz ]; then
    echo "New build archive found. Updating code..."
    as_sakai bin/clean-code.sh
    as_sakai tar xzf /tmp/sakai27x.tar.gz
else
    echo "No new build archive found (/tmp/sakai27x.tar.gz). Skipping code cleanup."
fi

sudo systemctl start ${SERVICE}
sudo systemctl is-active --quiet ${SERVICE} || { echo "${SERVICE} failed to start"; sudo systemctl status ${SERVICE} --no-pager; exit 1 }

if (( ${cleardb} == 1 )); then
    if [ -f "${DBSCRIPT}" ]; then
    	sleep 5m 
        mysql -f -h ${DBHOST} -u ${DBUSER} -p${DBPASS} ${DBNAME} -e "source ${DBSCRIPT}"
    fi
fi
