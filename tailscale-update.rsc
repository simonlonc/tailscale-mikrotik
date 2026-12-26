# tailscale-update: keeps Tailscale containers on the newest image release
#
# For every container whose remote-image matches imageMatch below, the script
# asks GitHub for the newest release of the repository the image comes from
# (ghcr.io/<owner>/<repo>) and, when it is newer than the container's image
# tag, pulls that version, keeping the image variant ("", -full, -armv5,
# -full-armv5). A container on a "latest" tag is switched to the matching
# version tag, so remote-image shows what is installed and the container is
# only restarted when there really is a new version. If the new version does
# not come up, the previous image is pulled again.
#
# It also starts a container that is set to start on boot but is not running,
# pulls the image again when it is missing, and removes the <root-dir>.backup
# copies that RouterOS leaves behind after a pull.
#
# Pulling needs RouterOS 7.22 or newer. The version check uses /tool/fetch
# and the daily run the scheduler: both must be allowed by device-mode (home
# mode blocks them, see /system/device-mode/print). Put "no-auto-update" in a
# container's comment to leave that container alone.
#
# Install (see docs/upgrading.md, "Option 1: automatic updates"), with
# <owner>/<repo> replaced:
#   /system/script/add name=tailscale-update source=([/tool/fetch url="https://raw.githubusercontent.com/<owner>/<repo>/main/tailscale-update.rsc" output=user as-value]->"data")
#   /system/scheduler/add name=tailscale-update start-time=07:47:00 interval=1d on-event="/system/script/run tailscale-update"

# ---- settings ----
# Containers whose remote-image matches this regular expression are managed
:local imageMatch "tailscale-mikrotik"
# Tailscale keeps its identity and keys in /var/lib/tailscale. Without a
# container mount there they live in root-dir and are lost with every pull,
# so such containers are not pulled unless this is true
:local allowStateInRootDir false

# ---- helpers ----
:local say do={ :put ("tailscale-update: " . $1); :log info ("tailscale-update: " . $1) }
:local warn do={ :put ("tailscale-update: " . $1); :log warning ("tailscale-update: " . $1) }
:local fail do={ :put ("tailscale-update: " . $1); :log error ("tailscale-update: " . $1) }

# Property p of item i in menu m. Read through :parse, so that a property this
# RouterOS version doesn't have can't break the whole script: getp then
# returns "" and hasp false
:local getp do={
  :local v ""
  :do {
    :local f [:parse (":return [" . $m . "/get " . $i . " " . $p . "]")]
    :set v [$f]
  } on-error={}
  :return $v
}
:local hasp do={
  :local ok false
  :do {
    :local f [:parse (":return [" . $m . "/get " . $i . " " . $p . "]")]
    :local v [$f]
    :set ok true
  } on-error={}
  :return $ok
}

# "1.106.8" -> 1106008, anything else -> -1
:local verNum do={
  :local s [:tostr $1]
  :if (!($s ~ "^[0-9]+[.][0-9]+[.][0-9]+\$")) do={ :return -1 }
  :local d1 [:find $s "."]
  :local rest [:pick $s ($d1 + 1) [:len $s]]
  :local d2 [:find $rest "."]
  :return ([:tonum [:pick $s 0 $d1]] * 1000000 + [:tonum [:pick $rest 0 $d2]] * 1000 + [:tonum [:pick $rest ($d2 + 1) [:len $rest]]])
}

# Version of the newest release of GitHub repository $1 ("owner/repo"), or ""
:local newestRelease do={
  :local ver ""
  :do {
    :local r [/tool/fetch url=("https://api.github.com/repos/" . $1 . "/releases/latest") http-header-field="User-Agent: MikroTik" output=user as-value]
    :local data ($r->"data")
    :local p [:find $data "\"tag_name\""]
    :if ([:typeof $p] != "nil") do={
      :local w [:pick $data ($p + 10) ($p + 80)]
      :local q1 [:find $w "\""]
      :if ([:typeof $q1] != "nil") do={
        :local w2 [:pick $w ($q1 + 1) [:len $w]]
        :local q2 [:find $w2 "\""]
        :if ([:typeof $q2] != "nil") do={ :set ver [:pick $w2 0 $q2] }
      }
    }
  } on-error={}
  :if ([:pick $ver 0 1] = "v") do={ :set ver [:pick $ver 1 [:len $ver]] }
  :return $ver
}

# Removes the <root-dir>.backup copies next to root-dir $1, returns how many
:local dropBackups do={
  :local n 0
  :if ([:len $1] > 0) do={
    :local re ("^" . $1 . "[.]backup")
    :foreach f in=[/file/find where name~($re . "[^/]*\$")] do={
      :do { /file/remove $f; :set n ($n + 1) } on-error={}
    }
    :do { /file/remove [/file/find where name~$re] } on-error={}
  }
  :return $n
}

# ---- main ----
:local canPull true
:do { :local t [:parse "/container/repull"] } on-error={ :set canPull false }
:local rosVer [/system/resource/get version]

:local cids [/container/find where remote-image~$imageMatch]
:if ([:len $cids] = 0) do={ $warn ("no container with a remote-image matching \"" . $imageMatch . "\"") }

:foreach cid in=$cids do={
  :local name [$getp m="/container" i=$cid p="name"]
  :if ([:len $name] = 0) do={ :set name [:tostr $cid] }
  :local img [$getp m="/container" i=$cid p="remote-image"]
  :local comment [$getp m="/container" i=$cid p="comment"]
  :local rootDir [$getp m="/container" i=$cid p="root-dir"]
  :if ([:pick $rootDir 0 1] = "/") do={ :set rootDir [:pick $rootDir 1 [:len $rootDir]] }
  :if ([:pick $rootDir ([:len $rootDir] - 1) [:len $rootDir]] = "/") do={ :set rootDir [:pick $rootDir 0 ([:len $rootDir] - 1)] }

  # [registry/]owner/repo[:tag] -> repoRef, tag
  :local lastSlash -1
  :for k from=0 to=([:len $img] - 1) do={ :if ([:pick $img $k] = "/") do={ :set lastSlash $k } }
  :local repoRef $img
  :local tag "latest"
  :local afterSlash [:pick $img ($lastSlash + 1) [:len $img]]
  :local colon [:find $afterSlash ":"]
  :if ([:typeof $colon] != "nil") do={
    :set repoRef [:pick $img 0 ($lastSlash + 1 + $colon)]
    :set tag [:pick $afterSlash ($colon + 1) [:len $afterSlash]]
  }
  # registry: the first part of repoRef if it is a host name, else registry-url
  :local path $repoRef
  :local host ""
  :local s1 [:find $repoRef "/"]
  :if ([:typeof $s1] != "nil") do={
    :local first [:pick $repoRef 0 $s1]
    :if (($first ~ "[.:]") || ($first = "localhost")) do={
      :set host $first
      :set path [:pick $repoRef ($s1 + 1) [:len $repoRef]]
    }
  }
  :if ($host = "") do={ :do { :set host [/container/config/get registry-url] } on-error={} }
  # 1.106.8-full -> version 1.106.8, variant -full
  :local tagVer $tag
  :local suffix ""
  :local dash [:find $tag "-"]
  :if ([:typeof $dash] != "nil") do={
    :set tagVer [:pick $tag 0 $dash]
    :set suffix [:pick $tag $dash [:len $tag]]
  }

  :local skip ""
  :if ([:typeof [:find $comment "no-auto-update"]] != "nil") do={ :set skip "its comment says no-auto-update" }
  :if (($skip = "") && ([:typeof [:find $img "@"]] != "nil")) do={ :set skip "it uses an image digest" }
  :if (($skip = "") && !($host ~ "ghcr[.]io")) do={ :set skip ("the image is not from ghcr.io (registry " . $host . ")") }
  :if (($skip = "") && !($path ~ "^[^/]+/[^/]+\$")) do={ :set skip ("unexpected image name " . $path) }
  :if (($skip = "") && ($suffix != "") && ($suffix != "-full") && ($suffix != "-armv5") && ($suffix != "-full-armv5")) do={ :set skip ("tag " . $tag . " is a custom build") }
  :if (($skip = "") && ($tagVer != "latest") && ([$verNum $tagVer] < 0)) do={ :set skip ("unknown tag " . $tag) }

  :if ($skip != "") do={
    $say ($name . ": skipped, " . $skip)
  } else={
    :local imgId [$getp m="/container" i=$cid p="image-id"]
    :local imgKnown [$hasp m="/container" i=$cid p="image-id"]
    :local runKnown [$hasp m="/container" i=$cid p="running"]
    :local isRunning ([$getp m="/container" i=$cid p="running"] = true)
    :local onBoot ([$getp m="/container" i=$cid p="start-on-boot"] = true)
    :local busy (([$getp m="/container" i=$cid p="extracting"] = true) || ([$getp m="/container" i=$cid p="downloading"] = true))
    :local wantRun ($isRunning || $onBoot)

    :local cands [:toarray ""]
    :local why ""
    :if ($busy) do={
      $say ($name . ": the image is being downloaded or extracted, trying again next time")
    } else={
      :local newest [$newestRelease $path]
      :local newNum [$verNum $newest]
      :if ($newNum < 0) do={ $warn ($name . ": could not read the newest release of " . $path . " from GitHub") }
      :if (($newNum >= 0) && ($newNum > [$verNum $tagVer])) do={
        :set cands (($repoRef . ":" . $newest . $suffix), $img)
        :if ($tagVer = "latest") do={
          :set why ("switching from tag " . $tag . " to " . $newest . $suffix . ", the version tag of the newest release")
        } else={
          :set why ("updating " . $tagVer . " -> " . $newest)
        }
      } else={
        :if ($imgKnown && ([:len $imgId] = 0)) do={
          :set cands ($img, $img)
          :set why "the container has no image, pulling it again"
        } else={
          :if ($runKnown && (!$isRunning) && $onBoot) do={
            $warn ($name . ": not running although start-on-boot=yes, starting it")
            :do { /container/start $cid } on-error={}
            :delay 20s
            :if ([$getp m="/container" i=$cid p="running"] = true) do={
              $say ($name . ": started")
            } else={
              :set cands ($img, $img)
              :set why "the container does not start, pulling the image again"
            }
          }
          :if (($newNum >= 0) && ([:len $cands] = 0)) do={ $say ($name . ": up to date (" . $tag . ")") }
        }
      }
    }

    :if (([:len $cands] > 0) && (!$canPull)) do={
      $fail ($name . ": " . $why . " needs RouterOS 7.22 or newer, this router runs " . $rosVer)
      :set cands [:toarray ""]
    }

    # Is /var/lib/tailscale a mount (from mountlists, or mounts before 7.21)?
    :if (([:len $cands] > 0) && (!$allowStateInRootDir)) do={
      :local lists [$getp m="/container" i=$cid p="mountlists"]
      :if ([:len $lists] = 0) do={ :set lists [$getp m="/container" i=$cid p="mounts"] }
      :local hasState false
      :foreach mt in=[/container/mounts/find] do={
        :local dst [$getp m="/container/mounts" i=$mt p="dst"]
        :local lname [$getp m="/container/mounts" i=$mt p="list"]
        :if ([:len $lname] = 0) do={ :set lname [$getp m="/container/mounts" i=$mt p="name"] }
        :if (([:len $lname] > 0) && ($dst ~ "^/var/lib/tailscale/?\$") && ([:typeof [:find $lists $lname]] != "nil")) do={ :set hasState true }
      }
      :if (!$hasState) do={
        $fail ($name . ": " . $why . " - not done: /var/lib/tailscale is not a container mount, so Tailscale's identity would be lost (see docs/setup.md, step 5, or set allowStateInRootDir)")
        :set cands [:toarray ""]
      }
    }

    # Room on the router's own storage for the new root-dir (about 5 MB, full
    # image 12 MB), and for the download unless tmpdir is on another disk such
    # as a RAM disk. Old .backup copies are removed first if needed
    :if ([:len $cands] > 0) do={
      :local onFlash true
      :local s2 [:find $rootDir "/"]
      :if ([:typeof $s2] != "nil") do={
        :local rootDisk [:pick $rootDir 0 $s2]
        :do { :if ([:len [/disk/find where slot=$rootDisk]] > 0) do={ :set onFlash false } } on-error={}
      }
      :local need 8
      :if ($suffix ~ "full") do={ :set need 16 }
      :local tmpDisk ""
      :do { :set tmpDisk [/container/config/get tmpdir] } on-error={}
      :if ([:pick $tmpDisk 0 1] = "/") do={ :set tmpDisk [:pick $tmpDisk 1 [:len $tmpDisk]] }
      :local s3 [:find $tmpDisk "/"]
      :if ([:typeof $s3] != "nil") do={ :set tmpDisk [:pick $tmpDisk 0 $s3] }
      :local tmpOnFlash true
      :if ([:len $tmpDisk] > 0) do={
        :do { :if ([:len [/disk/find where slot=$tmpDisk]] > 0) do={ :set tmpOnFlash false } } on-error={}
      }
      :if ($tmpOnFlash) do={ :set need ($need * 2) }
      :local free ([/system/resource/get free-hdd-space] / 1048576)
      :if ($onFlash && ($free < $need)) do={
        :local dropped [$dropBackups $rootDir]
        :if ($dropped > 0) do={ $say ($name . ": removed " . $dropped . " old root-dir backup(s) to make room") }
        :delay 2s
        :set free ([/system/resource/get free-hdd-space] / 1048576)
      }
      :if ($onFlash && ($free < $need)) do={
        $fail ($name . ": " . $why . " - not done: " . $free . " MiB free, about " . $need . " MiB needed")
        :set cands [:toarray ""]
      }
    }

    :if ([:len $cands] > 0) do={
      $say ($name . ": " . $why)
      :local rp [$getp m="/container" i=$cid p="restart-policy"]
      :local ri [$getp m="/container" i=$cid p="restart-interval"]
      :local rc [$getp m="/container" i=$cid p="restart-max-count"]
      :local stopKnown [$hasp m="/container" i=$cid p="stopped"]
      :local t 0

      :do { /container/stop $cid } on-error={}
      :if ($stopKnown) do={
        :while (([$getp m="/container" i=$cid p="stopped"] != true) && ($t < 60)) do={ :delay 2s; :set t ($t + 2) }
      } else={ :delay 10s }

      :local ok false
      :local final ""
      :local attempt 0
      :foreach cand in=$cands do={
        :if (!$ok) do={
          :set attempt ($attempt + 1)
          :if ($attempt > 1) do={ $warn ($name . ": trying again with " . $cand) } else={ $say ($name . ": pulling " . $cand) }
          :local dropped [$dropBackups $rootDir]
          :local oldId [$getp m="/container" i=$cid p="image-id"]
          :local started false
          :local seenBusy false
          # RouterOS 7.22+ pulls by itself when remote-image changes. If no pull
          # starts, or the image name stays the same, start one with repull
          :local doRepull true
          :if ($cand != [$getp m="/container" i=$cid p="remote-image"]) do={
            :do { /container/set $cid remote-image=$cand } on-error={ $warn ($name . ": could not set remote-image " . $cand) }
            :set doRepull false
          }
          :local round 0
          :while ((!$started) && ($round < 2)) do={
            :if ($doRepull) do={
              :do { :local f [:parse ("/container/repull " . $cid)]; $f } on-error={ $warn ($name . ": repull failed") }
            }
            :set doRepull true
            :set round ($round + 1)
            :set t 0
            :while ((!$started) && ($t < 30)) do={
              :delay 2s
              :set t ($t + 2)
              :if (([$getp m="/container" i=$cid p="extracting"] = true) || ([$getp m="/container" i=$cid p="downloading"] = true)) do={
                :set started true
                :set seenBusy true
              }
              :if ([$getp m="/container" i=$cid p="image-id"] != $oldId) do={ :set started true }
            }
          }

          # A very quick pull of an unchanged image can go unnoticed: accept an
          # image that is there under the asked-for name
          :if ((!$started) && ([:len [$getp m="/container" i=$cid p="image-id"]] > 0)) do={
            $warn ($name . ": did not see the pull of " . $cand . " happen, checking the container anyway")
            :set started true
          }

          # wait for the pull to finish: image present and no longer extracting
          :local done false
          :if ($started) do={
            :local idle 0
            :set t 0
            :while ((!$done) && ($t < 600)) do={
              :delay 3s
              :set t ($t + 3)
              :if (([$getp m="/container" i=$cid p="extracting"] = true) || ([$getp m="/container" i=$cid p="downloading"] = true)) do={
                :set seenBusy true
                :set idle 0
              } else={
                :if ([:len [$getp m="/container" i=$cid p="image-id"]] > 0) do={
                  :set done true
                } else={
                  :set idle ($idle + 3)
                  :if ($seenBusy && ($idle >= 30)) do={ :set t 600 }
                }
              }
            }
          }

          :if ($done && $wantRun) do={
            :delay 3s
            :if ([$getp m="/container" i=$cid p="running"] != true) do={ :do { /container/start $cid } on-error={} }
            :delay 20s
            :if ($runKnown) do={ :set done ([$getp m="/container" i=$cid p="running"] = true) }
          }
          # the pulled image must be the one asked for
          :if ($done && ([$getp m="/container" i=$cid p="remote-image"] != $cand)) do={ :set done false }
          :if ($done) do={
            :set ok true
            :set final $cand
          } else={
            $warn ($name . ": " . $cand . " did not come up")
          }
        }
      }

      # On some versions a /container/set without restart-policy resets it
      :if (([:len $rp] > 0) && ([$getp m="/container" i=$cid p="restart-policy"] != $rp)) do={
        :local cmd ("/container/set " . $cid . " restart-policy=" . $rp)
        :if ([:len [:tostr $ri]] > 0) do={ :set cmd ($cmd . " restart-interval=" . $ri) }
        :if ([:len [:tostr $rc]] > 0) do={ :set cmd ($cmd . " restart-max-count=" . $rc) }
        :do { :local f [:parse $cmd]; $f } on-error={ $warn ($name . ": could not restore restart-policy=" . $rp) }
      }

      :if ($ok && ($final = ($cands->0))) do={ $say ($name . ": done, now on " . $final) }
      :if ($ok && ($final != ($cands->0))) do={ $fail ($name . ": " . ($cands->0) . " did not work, back on " . $final) }
      :if (!$ok) do={ $fail ($name . ": the container is down, no image came up; the next run tries again") }
    }

    # leftovers of earlier pulls, also from pulls done by hand
    :if (!$busy) do={
      :local dropped [$dropBackups $rootDir]
      :if ($dropped > 0) do={ $say ($name . ": removed " . $dropped . " old root-dir backup(s)") }
    }
  }
}
