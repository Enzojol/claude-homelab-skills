<!-- Sources: https://tailscale.com/docs/reference/tailscale-cli/serve.md + https://tailscale.com/docs/features/tailscale-funnel.md -->
<!-- Retrieved: 2026-12-17 -->

# tailscale serve command

Last validated Jan 26, 2026

> **Note:**
>
> The CLI commands for both Tailscale Funnel and Tailscale Serve have changed in the 1.52 version of the Tailscale client. If you've used Funnel or Serve in previous versions, we recommend reviewing the CLI documentation.

`tailscale serve` lets you share a local service securely within your Tailscale network (known as a tailnet).

```shell
tailscale serve [flags] <target>
```

You can also choose to use [Tailscale Funnel][docs-funnel] with the [`tailscale funnel`][docs-tailscale-funnel] command to expose your service publicly, open to the entire internet.

Subcommands:

* [`status`][ar-get-the-status] Gets the status
* [`reset`][ar-reset-tailscale-serve] Resets the configuration
* [`drain`][ar-drain] Drain a [Service][docs-tailscale-services]
* [`clear`][ar-clear] Remove all [Service][docs-tailscale-services] configuration
* [`advertise`][ar-advertise] Advertise a [Service][docs-tailscale-services]
* [`get-config`][ar-get-config] Get [Service][docs-tailscale-services] configuration
* [`set-config`][ar-set-config] Set [Service][docs-tailscale-services] configuration

For various use cases and examples, refer to [Tailscale Serve examples][docs-serve-examples].

## Serve command flags

Available flags:

* `--accept-app-caps=<capability-1,capability-2,...>` [App capabilities][docs-grants-app-capabilities] to forward to the server (specify multiple capabilities with a comma-separated list).
* `--bg` Determines whether the command should run as a background process.
* `--http=<port>` Expose an HTTP server at the specified port.
* `--https=<port>` Expose an HTTPS server at the specified port (default).
* `--proxy-protocol=<version>` PROXY protocol version (`1` or `2`) for TCP forwarding.
* `--service=<service>` Serve for a [Tailscale Service][docs-tailscale-services], using the Service's own TailVIP instead of the device's IP address. `<service>` is a Service name, such as `svc:my-service`.
* `--set-path=<path>` Appends the specified path to the base URL for accessing the underlying service.
* `--tcp=<port>` Expose a TCP forwarder to forward TCP packets at the specified port.
* `--tls-terminated-tcp=<port>` Expose a TCP forwarder to forward TLS-terminated TCP packets at the specified port.
* `--tun` Configure a [Layer 3 Service][docs-l3-services] to forward all traffic to the local machine (default `false`); only supported for Services.
* `--yes` Update without interactive prompts.

The `tailscale serve` command accepts a target that can be a file, directory, text, or most commonly, the location to a service running on the local device. You can write the location to the local service as a port number (for example, `3000`), a partial URL (for example, `localhost:3000`), or a full URL including a path (for example, `tcp://localhost:3000/foo`, `https+insecure://localhost:3000/foo`).

## Use HTTPS and HTTP servers

```shell
tailscale serve --https=<port> <target> [off]
tailscale serve --http=<port> <target> [off]
```

The `serve` offers an HTTPS and HTTP server that has a few modes: a reverse proxy, a file server, and a static text server. HTTPS traffic uses an automatically provisioned TLS certificate. By default, the device's Tailscale daemon terminates the HTTPS connection.

* `--https=<port>` or `http=<port>` Specifies the port to listen on

* `--set-path=<path>` Is a slash-separated URL path. The root-level mount point would be `/` and would be matched by making a request to `https://my-node.example.ts.net/`, for example. For more information on how these path patterns are matched, refer to the Go [ServeMux][xt-go-servemux] documentation. Our mount points behave similarly.

* `<target>` Serve provides 4 options for serving content: an HTTP reverse proxy, a file, a directory, and static text. A reverse proxy lets you forward requests to a local HTTP web server. Providing a local file path provides the ability to serve files or directories of files. Serving static text is available mostly for debugging purposes and serves a static response.

  * **Reverse proxy**

    To serve as a reverse proxy to a local backend, provide the location of the `<target>` argument. You can write the location to the local service as a port number (for example, `3000`), a partial URL (for example, `localhost:3000`), or a full URL including a path (for example, `tcp://localhost:3000/foo`, `https+insecure://localhost:3000/foo`). Note that only `http://127.0.0.1` is supported for proxies.

    Example: `tailscale serve localhost:3000`

    Or, to serve over HTTP:

    Example: `tailscale serve --http=80 localhost:3000`

    HTTP servers are accessible using short MagicDNS names like `http://my-node`

  * **File server**

    Provide a full, absolute path to the file or directory of files you wish to serve. If you specify a directory, this renders a directory listing with links to files and subdirectories.

    Serving a file or directory requires root. Forwarding a port does not require root.

    * On Linux and on the [open source variant][docs-macos-variants] of the Tailscale client for macOS, run the command with `sudo`.
    * On Windows, run the command from an Administrator console.
    * The `tailscaled` daemon runs as root and opens the file itself, so the user who configures the file server must already be root.

    Example: `sudo tailscale serve /home/alice/blog/index.html`

    Due to macOS app sandbox limitations, this option only works when using Tailscale's [open source variant][docs-macos-variants]. If you've installed Tailscale on macOS through the Mac App Store or as a Standalone variant system extension, you can use Serve to share ports but not files or directories.

  * **Static text server**

    Specifying `text:<value>` as a `<target>` configures a static plain-text server.

    Example: `tailscale serve text:"Hello, world!"`

## Use the PROXY protocol

```shell
tailscale serve --proxy-protocol=<version> <target>
```

> **Note:**
>
> For most situations, users will likely use version `2`.

The [PROXY protocol][xt-haproxy-proxy-protocol] is a minimal network protocol that preserves information about a proxied connection (typically, the source IP address) through a proxy or load balancer and to the backend target. This lets the service that you're exposing with Serve determine the original IP address and port for connecting clients.

For example:

```shell
tailscale serve --proxy-protocol=2 --tls-terminated-tcp=443 tcp://127.0.0.1:9899
```

This command will return information similar to the following:

```shell
Available within your tailnet:

|-- tcp://serve-test.example.ts.net:443 (TLS terminated, PROXY protocol v2)
|-- tcp://100.101.102.103:443
|-- tcp://[fd7a:115c:a1e0::1111:2222]:443
|--> tcp://127.0.0.1:9899

Press Ctrl+C to exit.
```

The backend (running on `localhost:9899`) then gets the original source IP and port through the PROXY protocol.

## Use a TCP forwarder

```shell
tailscale serve --tcp=<port> tcp://localhost:<local-port> [off]
tailscale serve --tls-terminated-tcp=<port> tcp://localhost:<local-port> [off]
```

The `serve` command offers a TCP forwarder that you can use to forward both raw TCP packets and TLS-terminated TCP packets to a local TCP server like Caddy or other TCP-based protocols such as SSH or RDP. By default, the TCP forwarder forwards raw packets.

* `--tcp=<port>` Sets up a raw TCP forwarder listening on the specified port. You can use any valid port number.

* `--tls-terminated-tcp=<port>` Sets up a TLS-terminated TCP forwarder listening on the specified port. You can use any valid port number.

* `tcp://localhost:<local-port>` Specifies the local port to forward packets to.

## Use a valid certificate

```shell
tailscale serve <https:target>
```

If you have a valid certificate, use `https` in the `<target>` argument.

Example: `tailscale serve https://localhost:8443`

## Ignore invalid and self-signed certificate checks

```shell
tailscale serve <https+insecure:target>
```

If you run a local web server using HTTPS with a self-signed or otherwise invalid certificate, you can specify `https+insecure` as a special pseudo-protocol for your `tailscale serve` commands.

Example: `tailscale serve https+insecure://localhost:8443`

## Get the status

```shell
tailscale serve status [--json]
```

To get the status of your servers, you can use the `status` subcommand. This lists all the servers that are currently running on your device.

* `--json` If you want to get the status in JSON format, you can provide the `--json` argument.

  Example: `tailscale serve status --json`

> **Note:**
>
> Currently, `tailscale serve status` and `tailscale serve status --json` return different information. If you are seeking a list of Services, you can use the following command:
>
> ```shell
> tailscale serve get-config --all
> ```
>
> For more information, refer to our [GitHub issue][xt-gh-tailscale-issue-18289].

## Reset Tailscale Serve

```shell
tailscale serve reset
```

To clear out the current `tailscale serve` configuration, use the `reset` subcommand.

## Disable Tailscale Serve

* `[off]` To turn off a `tailscale serve` command, you can add `off` to the end of the command you used to turn it on. This will remove the server from the list of active servers. In `off` commands, the `<target>` argument is optional, but all original flags are required.

If this command turned on a server:

```shell
sudo tailscale serve --https=443 /home/alice/blog/index.html
```

You can turn it off by running:

```shell
sudo tailscale serve --https=443 /home/alice/blog/index.html off
```

You can omit the `<target>` argument, so these 2 commands are equivalent:

```shell
sudo tailscale serve --https=443 --set-path=/foo /home/alice/blog/index.html off
sudo tailscale serve --https=443 --set-path=/foo off
```

## Get service configuration

```shell
tailscale serve get-config <file> [flags]
```

Get the configuration for [Services][docs-tailscale-services] that this node is currently hosting in a format that can later be provided to `set-config`. This can be used to declare the configuration for a service host.

Available flags:

* `--all` Read configuration from all services.
* `--service=<service>` Read configuration from a specific service.

## Set service configuration

```shell
tailscale serve set-config <file> [flags]
```

Read the provided [configuration file][docs-tailscale-services-configuration-file] and use it to declare the configuration for either a single [Service][docs-tailscale-services] or for all Services that this node is hosting.

* `--all` Apply configuration to all services.
* `--service=<service>` Apply configuration to a specific service.

## Drain

```shell
tailscale serve drain <service>
```

Drain a [Service][docs-tailscale-services] from the current node.

Use this command to gracefully remove a Service from the current node without disrupting existing connections. No new connections will be accepted, but existing connections will continue to work until they are closed.

`<service>` should be a Service name. For example: `svc:my-service`.

## Clear

```shell
tailscale serve clear <service>
```

Remove all handlers configured for the specified [Service][docs-tailscale-services].

`<service>` should be a Service name. For example: `svc:my-service`.

## Advertise

```shell
tailscale serve advertise <service>
```

Advertise this node as a [Service][docs-tailscale-services] host for the tailnet.

This command can be useful to bring a Service host back online after it has been [drained][ar-drain]. This is not needed if you are using `tailscale serve` to initialize a Service.

`<service>` should be a Service name. For example: `svc:my-service`.

Available flags:

* `--service=<service>` Apply configuration to a particular service.

## Effects of rebooting and restarting

If you use the `tailscale serve` command with the [`-bg`][ar-serve-command-flags] flag, it runs persistently in the background until you [disable][ar-disable-tailscale-serve] it. When you reboot the device or restart Tailscale from the command line using [`tailscale down`][docs-cli-down] and [`tailscale up`][docs-cli-up], Serve automatically resumes sharing.

If you use the `tailscale serve` command without the `-bg` flag, then reboot the device or restart Tailscale from the command line, you must restart Serve manually to resume sharing.

> **Note:**
>
> When you use the `tailscale serve` command with [Tailscale Services][docs-tailscale-services], it runs in the background by default.

[ar-advertise]: #advertise

[ar-clear]: #clear

[ar-disable-tailscale-serve]: #disable-tailscale-serve

[ar-drain]: #drain

[ar-get-config]: #get-service-configuration

[ar-get-the-status]: #get-the-status

[ar-reset-tailscale-serve]: #reset-tailscale-serve

[ar-set-config]: #set-service-configuration

[ar-serve-command-flags]: #serve-command-flags

[docs-cli-down]: /docs/reference/tailscale-cli#down

[docs-cli-up]: /docs/reference/tailscale-cli#up

[docs-funnel]: /docs/features/tailscale-funnel

[docs-grants-app-capabilities]: /docs/features/access-control/grants/grants-app-capabilities

[docs-l3-services]: /docs/features/tailscale-services#layer-3-endpoints-network-layer

[docs-macos-variants]: /docs/concepts/macos-variants

[docs-serve-examples]: /docs/reference/examples/serve

[docs-tailscale-funnel]: /docs/reference/tailscale-cli/funnel

[docs-tailscale-services-configuration-file]: /docs/reference/tailscale-services-configuration-file

[docs-tailscale-services]: /docs/features/tailscale-services

[xt-gh-tailscale-issue-18289]: https://github.com/tailscale/tailscale/issues/18289

[xt-go-servemux]: https://pkg.go.dev/net/http#ServeMux

[xt-haproxy-proxy-protocol]: https://www.haproxy.com/blog/use-the-proxy-protocol-to-preserve-a-clients-ip-address

---

# Tailscale Funnel

Last validated Jan 20, 2026

> **Note:** Tailscale Funnel is currently in beta.

> **Note:** Tailscale Funnel is available for [all plans](/pricing).

Tailscale Funnel lets you route traffic from the broader internet to a local service running on a device in your Tailscale network (known as a tailnet). You can use it to share a local service, like a web app, for anyone to access—even if they don't use Tailscale.

> **Tip:**
>
> If you'd like to share local services only with other devices in your tailnet, use [Tailscale Serve][docs-serve] instead. Also check out [Funnel vs. sharing][docs-funnel-vs-sharing].

> **Note:**
>
> The following related video provides additional context and examples.

[Serve and Funnel | Tailscale Explained (video)](https://www.youtube.com/watch?v=MpxmfpCl20c)

Explore the following topics to find more information about Tailscale Funnel:

* [Get started with Funnel][ar-get-started]
* [How Funnel works][ar-how-funnel-works]
* [The `tailscale funnel` command][docs-tailscale-funnel]
* [Troubleshoot Funnel][ar-troubleshoot-funnel]
* [Funnel examples][docs-funnel-examples]

## How Funnel works

Funnel exposes a local resource to the internet through a unique Funnel URL. Using Funnel to share a local resource creates an encrypted tunnel from the internet to a specific resource on your device. Tailscale does this using a TCP proxy and Funnel relay servers.

![Diagram showing how Tailscale Funnel works](features/tailscale-funnel/funnel-diagram.png)

When you share a local resource with Funnel, it creates a unique Funnel URL that you can share. When someone uses your Funnel URL, their device sends a request to the Funnel relay server. After receiving the request, the Funnel relay server will establish a TCP proxy to your device using Tailscale. This proxy is an encrypted tunnel between the local resource and the device accessing the Funnel URL that points to it. Using a TCP proxy protects the shared data and lets Tailscale hide the IP address of your local device. The Funnel relay server cannot decrypt data sent over this proxy.

Where to go next

The process, from creating a Funnel to accessing a resource shared through it, involves:

* [Creating and sharing the Funnel URL][ar-creating-funnel].
* [Resolving the Funnel URL to an IP address][ar-resolving-funnel-url].
* [Establishing an encrypted proxy][ar-establishing-encrypted-proxy].
* [Serving the shared resource through the proxy][ar-serving-shared-resource].

### Creating and sharing the Funnel URL

When you share a local resource with Funnel, it creates a unique Funnel URL that you can share. The generated URL points only to the specific resource you used Funnel to share. So, if you share a local web server, the Funnel only shares that specific web server. Likewise, if you share a file or directory, the Funnel only shares the specific file or directory.

### Resolving the Funnel URL to an IP address

When a device tries to access a Funnel URL, it first contacts public DNS servers to resolve the URL to an IP address. These DNS servers respond with the IP address of a Funnel relay server, not your device's IP address. This step hides your device's location from the public internet. After resolving the URL to an IP address, the device sends a request to the Funnel relay server.

### Establishing an encrypted proxy

After receiving the request, the Funnel relay server creates a TCP proxy to your device over Tailscale. This proxy acts as an encrypted relay between the Funnel relay server and your device. It ensures that your device's IP address is never exposed to the internet.

Funnel relay servers do not decrypt the traffic between public devices and your device. This ensures that Tailscale cannot access or read any content. It maintains end-to-end [encryption][docs-encryption] and privacy.

The Tailscale server running on your device receives the encrypted request from the TCP proxy. It then terminates the [TLS][xt-wiki-tls] connection and passes the decrypted request to the local service you exposed through Funnel. The local service processes the request and generates a response.

### Serving the shared resource through the proxy

After the local server on your device processes the request, it sends the response to the Tailscale server on your device. The Tailscale server then encrypts the response and sends it back to the Funnel relay server over the established TCP proxy.

Upon receiving the encrypted response, the Funnel relay server forwards it to the user's device. It does not decrypt its contents; it maintains the end-to-end encryption of the data. Finally, the user's device ends the TLS connection. It then decrypts the response and shows the requested information to the user accessing the Funnel URL.

## Get started with Funnel

Tailscale Funnel is disabled by default, but you can use the [Tailscale CLI][docs-cli] to enable the Funnel service and create Funnels.

### Requirements and limitations

Funnel requires the following to work:

* Tailscale v1.38.3 or later.
* [MagicDNS][docs-magicdns] enabled for your tailnet.
* [HTTPS][docs-enabling-https] enabled and valid HTTPS certificates for your tailnet.
* A funnel [node attribute][docs-node-attribute] in your tailnet policy file. This attribute tells Tailscale which tailnet users can use Funnel.

Additionally, Funnel has the following limitations:

* Funnel can only use DNS names in your [tailnet's domain][docs-tailnet-name] (`tailnet-name.ts.net`).
* Funnel can only listen on ports `443`, `8443`, and `10000`.
* Funnel only works over [TLS][xt-wiki-tls]-encrypted connections.
* Traffic sent over a Funnel is subject to non-configurable bandwidth limits.
* Funnel only works on platforms that can run the Tailscale CLI.
* To use Funnel on macOS, you must use one of the [open source variants of the Tailscale application for macOS][docs-macos-variants].
* Serving a file, directory, or Unix socket requires root. Forwarding a port does not require root.
  * On Linux and on the [open source variant][docs-macos-variants] of the Tailscale client for macOS, run the command with `sudo`.
  * On Windows, run the command from an Administrator console.
* The same port number cannot be used for Serve (available only within the tailnet) and Funnel (available within the tailnet and to the public) at the same time.
  * If the most recent command to configure the port was `serve`, then the port will be completely private.
  * If the most recent command to configure the port was `funnel`, then the port will be completely public.

When you enable Funnel using the Tailscale CLI, Tailscale automatically creates valid HTTPS certificates and updates your tailnet policy file. By default, it lets any users in the `autogroup:member` [autogroup][docs-policy-syntax-autogroups] to use Funnel. You can adjust this by manually updating your tailnet policy file.

> **Warning:**
>
> It is possible to frequently request a new certificate and exceed Let's Encrypt's rate limits. As a result, you may find yourself waiting 34 hours until you can try again. For more information, refer to Let's Encrypt's [rate limits documentation][xt-letsencrypt-rate-limits].

### Enable Funnel

Use the [`tailscale funnel`][docs-tailscale-funnel] command to enable Funnel. The command triggers a web interface that prompts you to approve enabling Funnel. After you approve it, Tailscale will create valid HTTPS certificates for your tailnet and add a funnel node attribute to your tailnet policy file.

### Create a Funnel

To create a Funnel, use the `tailscale funnel` command and pass the target you want to share. You can share a service, a file, or a directory. You can also optionally pass any of the [available flags][docs-tailscale-funnel-flags].

```shell
tailscale funnel 3000
Available on the internet:
https://amelie-workstation.pango-lin.ts.net

|-- / proxy http://127.0.0.1:3000

Press Ctrl+C to exit.
```

When you use Tailscale Funnel, the Funnel relay servers show up in your device's list of Tailscale peers. All peers using the command [`tailscale status --json`][docs-cli-status] display.

> **Warning:**
>
> Sharing files and directories with Funnel only works with the [open source variants][docs-macos-variants] of the Tailscale client for macOS. Other variants have sandbox limitations.
>
> You can only use Funnel to share ports if you installed Tailscale for macOS from the App Store or as a Standalone variant system extension.

## Resources

* Explore the collection of [Funnel use case examples][docs-funnel-examples] for inspiration and ideas.
* [Use the PROXY protocol][docs-tailscale-funnel-proxy-protocol].
* [Use the TCP forwarder][docs-tailscale-funnel-tcp-forwarder].
* [Reset the Funnel configuration][docs-tailscale-funnel-reset-funnel].
* [Disable Funnel][docs-tailscale-funnel-disable-funnel].

## Troubleshooting

Trouble with Funnels is usually related to one of the following issues:

* [Funnel node attribute][ar-funnel-node-attribute]
* [HTTPS certificates][ar-https]
* [Access controls][ar-access-controls]
* [DNS propagation][ar-dns]

### Funnel node attribute

Tailscale Funnel requires a [node attribute][docs-node-attribute] (`nodeAttrs`) of `funnel` in your tailnet policy file to tell Tailscale who can use Funnel. If you use the Tailscale CLI to enable Funnel, Tailscale ensures this requirement is met. Alternatively, you can manually add the node attribute for Funnel. You need to be an [Owner, Admin, or Network admin](/docs/reference/user-roles/) of a tailnet to modify a tailnet policy file.

1. Open the [Access controls](https://console.tailscale.com/admin/acls) page of the admin console.
2. Expand the Funnel section and select **Add Funnel to policy**.

This adds the default `nodeAttrs` section and saves the tailnet policy file automatically.

```json
"nodeAttrs": [
  {
    "target": ["autogroup:member"],
    "attr":   ["funnel"],
  },
],
```

> **Tip:**
>
> You can use the [visual policy editor][docs-visual-editor] to manage your tailnet policy file. Refer to the [visual editor reference][docs-visual-editor-reference] for guidance on using the visual editor.

[docs-visual-editor]: /docs/features/visual-editor

[docs-visual-editor-reference]: /docs/reference/visual-editor

### HTTPS certificates

Tailscale Funnel requires valid [HTTPS certificates][docs-enabling-https] for your tailnet to automatically provision TLS certificates for your unique tailnet DNS name. If you use the Tailscale CLI to enable Funnel, Tailscale ensures this requirement is met.

### Access controls

If the funnel node attribute in your tailnet policy file doesn't permit you to use Funnel, you won't be able to. The default node attribute to enable Funnel includes all tailnet members by default, but [Owners, Admins, and Network admins](/docs/reference/user-roles/) can modify this to further restrict access.

### DNS propagation

Public DNS records can take up to 10 minutes to show up for your tailnet domain. This delay might prevent someone from using a Funnel URL until the public DNS records are updated.

[ar-access-controls]: #access-controls

[ar-creating-funnel]: #creating-and-sharing-the-funnel-url

[ar-dns]: #dns-propagation

[ar-establishing-encrypted-proxy]: #establishing-an-encrypted-proxy

[ar-funnel-node-attribute]: #funnel-node-attribute

[ar-get-started]: #get-started-with-funnel

[ar-how-funnel-works]: #how-funnel-works

[ar-https]: #https-certificates

[ar-resolving-funnel-url]: #resolving-the-funnel-url-to-an-ip-address

[ar-serving-shared-resource]: #serving-the-shared-resource-through-the-proxy

[ar-troubleshoot-funnel]: #troubleshooting

[docs-cli-status]: /docs/reference/tailscale-cli#status

[docs-cli]: /docs/reference/tailscale-cli

[docs-enabling-https]: /docs/how-to/set-up-https-certificates

[docs-encryption]: /docs/concepts/tailscale-encryption

[docs-funnel-examples]: /docs/reference/examples/funnel

[docs-funnel-vs-sharing]: /docs/reference/funnel-vs-sharing

[docs-macos-variants]: /docs/concepts/macos-variants

[docs-magicdns]: /docs/features/magicdns

[docs-node-attribute]: /docs/reference/syntax/policy-file#node-attributes

[docs-policy-syntax-autogroups]: /docs/reference/syntax/policy-file#autogroups

[docs-serve]: /docs/features/tailscale-serve

[docs-tailnet-name]: /docs/concepts/tailnet-name

[docs-tailscale-funnel-disable-funnel]: /docs/reference/tailscale-cli/funnel#turn-tailscale-funnel-off

[docs-tailscale-funnel-flags]: /docs/reference/tailscale-cli/funnel#funnel-command-flags

[docs-tailscale-funnel-proxy-protocol]: /docs/reference/tailscale-cli/funnel#use-the-proxy-protocol

[docs-tailscale-funnel-reset-funnel]: /docs/reference/tailscale-cli/funnel#reset-tailscale-funnel

[docs-tailscale-funnel-tcp-forwarder]: /docs/reference/tailscale-cli/funnel#use-a-tcp-forwarder

[docs-tailscale-funnel]: /docs/reference/tailscale-cli/funnel

[xt-letsencrypt-rate-limits]: https://letsencrypt.org/docs/rate-limits/

[xt-wiki-tls]: https://en.wikipedia.org/wiki/Transport_Layer_Security
