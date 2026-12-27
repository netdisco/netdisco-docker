[![CPAN version](https://badge.fury.io/pl/App-Netdisco.svg)](https://metacpan.org/pod/App::Netdisco)
[![Docker Image](https://img.shields.io/badge/docker%20images-ready-blue.svg)](https://hub.docker.com/r/netdisco/netdisco)
[![Helm Chart](https://img.shields.io/badge/helm%20chart-available-blue.svg)](https://github.com/netdisco/helm-charts)

**Netdisco** is a web-based network management tool suitable for small to very large networks. IP and MAC address data is collected into a PostgreSQL database using SNMP, CLI, or device APIs. Some of the things you can do with Netdisco:

* Locate a machine on the network by MAC or IP and show the switch port it lives at
* Turn off a switch port, or change the VLAN or PoE status of a port
* Inventory your network hardware by model, vendor, software and operating system
* Pretty pictures of your network

See the demo at: [https://netdisco-demo-jyxhs.ondigitalocean.app/](https://netdisco-demo-jyxhs.ondigitalocean.app/)

Netdisco includes a lightweight web server for the interface, a backend daemon to gather data from your network, and a command line interface for troubleshooting. There is a simple configuration file in YAML format. 

##  Docker Deployment

Container images are provided for `linux/arm64` and `linux/amd64`.

The following commands use `docker compose` but you can use `docker-compose` instead if that's what you installed.

On Linux hosts, create these directories and allow the service uid (`901`) to write into it:

*(this step is only necessary on Linux hosts and can be omitted in the macOS and Windows versions of Docker)*

    mkdir -p netdisco/{logs,config,nd-site-local} 
    sudo chown -R 901:901 netdisco

###  New Deployments

Download `compose.yaml` and start everything:

    curl -Ls -o compose.yaml https://tinyurl.com/nd2-dockercompose
    docker compose up --detach

This runs the database, backend daemon, and web frontend listening on port 5000.

The default configuration is available in `netdisco/config/deployment.yml`. The daemons automatically restart when you save changes to this file. Logs are available in `netdisco/logs/`.

The web frontend asks for a login. Create the first user, an administrator, and see its password with:

    docker compose exec netdisco-backend netdisco-do password -e admin -p admin

Log in with it, then visit the `Admin -> User Management` menu item to add your own users. Without `-p admin`, the same command gives an existing user a new password.

If you have a device using the SNMP community `public`, enter it in the Netdisco homepage and click "Discover".

To run without logins, as earlier versions did by default, set `no_auth: true` in `deployment.yml` and create the user that everyone then is:

    docker compose exec netdisco-backend netdisco-do password -e guest -p admin

Everyone who can reach the web port is then an administrator.

###  Upgrading or Re-deploying

Read the [Release Notes](https://github.com/netdisco/netdisco/wiki/Release-Notes) first: some releases need changes before you upgrade. Then pull new images and recreate the containers:

    docker compose down
    curl -Ls --clobber -o compose.yaml https://tinyurl.com/nd2-dockercompose
    docker compose pull
    docker compose --profile with-pg-upgrade up --remove-orphans --force-recreate --detach

Note carefully the commands used. The PostgreSQL database, and Netdisco's schema, will both be upgraded.

Installs made before 2.123000 may still have `no_auth: true` in `deployment.yml`, which makes everyone who can reach the web port an administrator. To turn logins on, create an administrator with the command under [New Deployments](#new-deployments), then set `no_auth: false`.

##  When the database upgrade stops

If a schema upgrade fails, the `netdisco-db-init` container exits and the stack does not start. Its log (`docker compose logs netdisco-db-init`) names the value to use. Set `NETDISCO_DB_DEPLOY_ARGS` to it in `.env`, for example:

    NETDISCO_DB_DEPLOY_ARGS=--force-step 57

then rerun the same `up` command you used for the upgrade. Remove the line after the stack starts. A leftover `--force-step` only warns, but a leftover `--redeploy-all` replays the whole deployment on every start. Adding `--check` compares the database with the expected schema and never blocks the start; it runs after the upgrade, which uses any other option given with it.

##  Using an external PostgreSQL database

We have a [mix-in Docker Compose file](https://github.com/netdisco/netdisco-docker/raw/refs/heads/master/compose.mixin.extpg.yaml) for this. It stops our own database container from running and will look to either [environment variables](https://github.com/netdisco/netdisco/wiki/Environment-Variables) or a local `deployment.yml` configuration file for connection details.

Download the mix-in and start the services:

    curl -Ls -O https://github.com/netdisco/netdisco-docker/raw/refs/heads/master/compose.mixin.extpg.yaml
    docker compose -f compose.yaml -f compose.mixin.extpg.yaml up --detach

If the database is on the same host as your Docker service, then use `host.docker.internal` for its hostname (either in the configuration file or with the `NETDISCO_DB_HOST` environment variable).

The `with-pg-upgrade` profile isn't designed for an external database; you'll need to take care of PostgreSQL upgrades yourself. Netdisco will still manage schema updates every time it starts, though.

##  Pointing at a different configuration file

We have an example [mix-in Docker Compose file](https://github.com/netdisco/netdisco-docker/raw/refs/heads/master/compose.mixin.homeenv.yaml) for this. The example points to `deployment.yml` in a user's home directory.

Download the mix-in and start the services:

    curl -Ls -O https://github.com/netdisco/netdisco-docker/raw/refs/heads/master/compose.mixin.homeenv.yaml
    docker compose -f compose.yaml -f compose.mixin.homeenv.yaml up --detach

Edit the mix-in to point to another location.

##  Refreshing MAC vendors

The following command will download and update the MAC vendor database:

    curl -Ls https://github.com/netdisco/upstream-sources/raw/refs/heads/master/bootstrap/netdisco-lookup-tables.sql | docker compose exec -T netdisco-backend /home/netdisco/bin/netdisco-env psql

Each containerised Netdisco release also includes the latest MAC vendors, and automatically updates them when starting.

##  Updating the MIBs

The images include the MIBs. To update them, pull new images and recreate the containers, as described in [Upgrading or Re-deploying](#upgrading-or-re-deploying). Do not run `netdisco-deploy` inside a container: its changes are lost when the container is recreated.

##  Tips

The [netdisco-do](https://metacpan.org/dist/App-Netdisco/view/bin/netdisco-do) utility can be run like this (or without `<action>` to get help):

    docker compose exec netdisco-backend netdisco-do <action> ...

If you're unable to download the `compose.yaml` file using our TinyURL above, it can be found here: https://github.com/netdisco/netdisco-docker/raw/refs/heads/master/docker-compose.yml

Local web or backend plugins can be installed into `netdisco/nd-site-local/` as per [our documentation](https://github.com/netdisco/netdisco/wiki). The PostgreSQL data files are stored in `netdisco/postgresql/` or `netdisco/pgdata/` and we do not advise touching them (unless you wish to reinitialize the system).

The `NETDISCO_RO_COMMUNITY` environment variable allows you to override the default of `public` (and avoiding the need to edit the configuration file).

A `/health` endpoint (suitable for container/load-balancer health probes) is available when `health_path: '/health'` is set in `deployment.yml`.

##  Rebuilding

If you wish to build the images locally, use a modern version of Docker which will include Docker Bake.

    COMMITTISH=HEAD docker buildx bake

Replace `HEAD` with the Git reference you wish to build from the [Netdisco repository](https://github.com/netdisco/netdisco); the
name of a branch works well. You can also add `NETDISCO_GIT_URL` to point to any other online repo, or a local folder.

This default target rebuilds only "netdisco-backend" and "netdisco-web". You can use the `standalone` target to rebuild with "netdisco-postgresql",
or the `all` target to rebuild with both "netdisco-postgresql" and "netdisco-postgresql-13".

The build images will NOT be tagged with "netdisco" prefix (they will look like "localhost:5000/netdisco:HEAD-web" in `docker images --tree`). To use them
with our Docker Compose files (as above), we have a [mix-in file](https://github.com/netdisco/netdisco-docker/raw/refs/heads/master/compose.mixin.localregistry.yaml):

    COMMITTISH=HEAD docker compose -f compose.yaml -f compose.mixin.localregistry.yaml up

Specifying the `COMMITTISH` will ensure you run the same images you just built (in case there are others in your Docker).

##  Kubernetes / OpenShift

A Helm chart for deploying these container images on Kubernetes or Red Hat OpenShift is maintained at [netdisco/helm-charts](https://github.com/netdisco/helm-charts).

## Getting Support

We have several other pages with tips for [understanding and troubleshooting Netdisco](https://github.com/netdisco/netdisco/wiki/Troubleshooting), [tips and tricks for specific platforms](https://github.com/netdisco/netdisco/wiki/Vendor-Tips), and [all the configuration options](https://github.com/netdisco/netdisco/wiki/Configuration).

You can also speak to someone in the [`#netdisco@libera`](https://web.libera.chat/#netdisco) IRC channel, or on the [community email list](https://lists.sourceforge.net/lists/listinfo/netdisco-users).

## Credits

Thanks to Ira W. Snyder and LBegnaud for inspiration. Thanks also to the PostgreSQL project for great examples of docker magic. We build with the support of the excellent GitHub Actions service. 
