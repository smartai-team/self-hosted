import XCTest
@testable import Smart_AI_Teams

final class APIModelDecodingTests: XCTestCase {
    func testDecodesMobileExchangeSnakeCase() throws {
        let json = """
        {
          "ok": true,
          "access_token": "access-1",
          "refresh_token": "refresh-1",
          "expires_in": 3600,
          "user": { "email": "you@co.com", "name": "You" },
          "tenant_id": "tenant-a"
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(MobileExchangeResponse.self, from: json)
        XCTAssertEqual(decoded.accessToken, "access-1")
        XCTAssertEqual(decoded.refreshToken, "refresh-1")
        XCTAssertEqual(decoded.user.email, "you@co.com")
        XCTAssertEqual(decoded.tenantId, "tenant-a")
    }

    func testDecodesTaskList() throws {
        let json = """
        {
          "ok": true,
          "tasks": [
            {
              "id": "t1",
              "title": "Ship iOS",
              "status": "in_progress",
              "assignee_ids": ["main"],
              "project_id": "mobile-app",
              "due_at": "2026-05-26T12:00:00.000Z"
            }
          ]
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(TasksListResponse.self, from: json)
        XCTAssertEqual(decoded.tasks.count, 1)
        XCTAssertEqual(decoded.tasks[0].assigneeIds, ["main"])
        XCTAssertEqual(decoded.tasks[0].projectId, "mobile-app")
        XCTAssertEqual(decoded.tasks[0].dueAt, "2026-05-26T12:00:00.000Z")
    }

    func testDecodesChatSessionWithChannel() throws {
        let json = """
        {
          "ok": true,
          "sessions": [
            {
              "id": "s1",
              "agent_id": "main",
              "title": "#launch",
              "channel_id": "channel-launch",
              "channel_name": "launch",
              "mode": "custom",
              "last_snippet": "hello"
            }
          ]
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(ChatSessionsResponse.self, from: json)
        XCTAssertTrue(decoded.sessions[0].isChannel)
        XCTAssertEqual(decoded.sessions[0].channelName, "launch")
    }

    func testDecodesChatMessagePersistedRunActivity() throws {
        let json = """
        {
          "ok": true,
          "session": {
            "id": "s1",
            "agent_id": "main",
            "title": "Chat",
            "mode": "custom"
          },
          "messages": [
            {
              "id": "m1",
              "sessionId": "s1",
              "role": "assistant",
              "author": "main",
              "text": "Done.",
              "createdAt": "2026-06-21T00:00:00.000Z",
              "runtimeTrace": [
                {
                  "at": "2026-06-21T00:00:00.100Z",
                  "kind": "status",
                  "phase": "connecting_gateway_ws",
                  "label": "connecting_gateway_ws"
                },
                {
                  "at": "2026-06-21T00:00:00.200Z",
                  "kind": "tool",
                  "phase": "response.output_item.added",
                  "name": "browser_search",
                  "label": "browser_search"
                }
              ],
              "runSegments": [
                {
                  "id": "activity_1",
                  "kind": "activity",
                  "items": [
                    {
                      "at": "2026-06-21T00:00:00.100Z",
                      "kind": "status",
                      "phase": "connecting_gateway_ws",
                      "label": "connecting_gateway_ws"
                    }
                  ]
                },
                {
                  "id": "text_1",
                  "kind": "text",
                  "text": "Done."
                }
              ]
            }
          ]
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(ChatSessionDetailResponse.self, from: json)
        let message = try XCTUnwrap(decoded.messages.first)
        XCTAssertEqual(message.runtimeTrace?.count, 2)
        XCTAssertEqual(message.runtimeTrace?.last?.name, "browser_search")
        XCTAssertEqual(message.runSegments?.count, 2)
        if case let .text(_, content)? = message.runSegments?.last {
            XCTAssertEqual(content, "Done.")
        } else {
            XCTFail("Expected persisted text segment")
        }
    }

    func testDecodesChatSessionDetailWithSubagentRunSegments() throws {
        let json = """
        {
          "ok": true,
          "session": {
            "id": "s1",
            "agent_id": "main",
            "title": "Chat",
            "mode": "custom"
          },
          "messages": [
            {
              "id": "m1",
              "sessionId": "s1",
              "role": "assistant",
              "author": "main",
              "text": "Delegated.",
              "createdAt": "2026-06-21T00:00:00.000Z",
              "runSegments": [
                {
                  "id": "subagent_saj_1",
                  "kind": "subagent",
                  "jobId": "saj_1",
                  "agentId": "research",
                  "status": "done",
                  "latestLabel": "Finished research",
                  "items": [
                    {
                      "at": "2026-06-21T00:00:00.100Z",
                      "kind": "status",
                      "phase": "subagent_spawned",
                      "label": "Spawned research"
                    }
                  ],
                  "responseText": "Findings ready."
                },
                {
                  "id": "text_1",
                  "kind": "text",
                  "text": "Delegated."
                },
                {
                  "id": "future_1",
                  "kind": "future_kind",
                  "payload": {"x": 1}
                }
              ]
            }
          ]
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(ChatSessionDetailResponse.self, from: json)
        let message = try XCTUnwrap(decoded.messages.first)
        XCTAssertEqual(message.runSegments?.count, 3)
        if case let .subagent(_, jobId, agentId, status, latestLabel, items, responseText, error)? = message.runSegments?.first {
            XCTAssertEqual(jobId, "saj_1")
            XCTAssertEqual(agentId, "research")
            XCTAssertEqual(status, "done")
            XCTAssertEqual(latestLabel, "Finished research")
            XCTAssertEqual(items.count, 1)
            XCTAssertEqual(responseText, "Findings ready.")
            XCTAssertNil(error)
        } else {
            XCTFail("Expected subagent segment")
        }
        if case .ignored? = message.runSegments?.last {
            // forward-compat skip
        } else {
            XCTFail("Expected unknown kind to decode as ignored")
        }
    }

    func testDecodesChatHistoryWhenTraceDetailIsObject() throws {
        let json = """
        {
          "ok": true,
          "session": { "id": "s1", "agent_id": "main", "title": "Chat" },
          "messages": [
            "not-a-message",
            {
              "id": "m1",
              "role": "assistant",
              "author": "main",
              "text": "Approved and running.",
              "runtimeTrace": [
                {
                  "at": "2026-09-26T00:00:00.000Z",
                  "kind": "status",
                  "phase": "chat_approval_continue_bridge_allowed",
                  "name": null,
                  "detail": { "label": "Allowed" },
                  "label": "Allowed"
                },
                {
                  "at": "2026-09-26T00:00:01.000Z",
                  "kind": "tool",
                  "phase": "tool",
                  "name": "exec",
                  "detail": { "arguments": { "command": "ls" } },
                  "label": "exec"
                }
              ],
              "runSegments": [
                {
                  "id": "activity_1",
                  "kind": "activity",
                  "items": [
                    {
                      "at": "2026-09-26T00:00:00.000Z",
                      "kind": "status",
                      "phase": "chat_work_continue_bridge",
                      "detail": { "label": "Planning next steps" },
                      "label": "Planning next steps"
                    }
                  ]
                }
              ]
            }
          ]
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(ChatSessionDetailResponse.self, from: json)
        XCTAssertEqual(decoded.messages.count, 1)
        let message = try XCTUnwrap(decoded.messages.first)
        XCTAssertEqual(message.text, "Approved and running.")
        XCTAssertEqual(message.runtimeTrace?.count, 2)
        XCTAssertEqual(message.runtimeTrace?.first?.detail, "Allowed")
        XCTAssertEqual(message.runtimeTrace?.first?.label, "Allowed")
        XCTAssertEqual(message.runtimeTrace?.last?.name, "exec")
        XCTAssertNil(message.runtimeTrace?.last?.detail)
        if case let .activity(_, items)? = message.runSegments?.first {
            XCTAssertEqual(items.first?.detail, "Planning next steps")
            XCTAssertEqual(items.first?.label, "Planning next steps")
        } else {
            XCTFail("Expected activity segment")
        }
    }

    func testDecodesProjectsList() throws {
        let json = """
        {
          "ok": true,
          "projects": [
            { "id": "launch", "name": "Launch", "color": "#10b981" }
          ]
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(ProjectsListResponse.self, from: json)
        XCTAssertEqual(decoded.projects.first?.id, "launch")
        XCTAssertEqual(decoded.projects.first?.color, "#10b981")
    }

    func testDecodesAPIEnvelopeErrorCode() throws {
        let json = #"{"ok":false,"error":"Workspace busy","code":"WORKSPACE_NOT_READY"}"#.data(using: .utf8)!
        let env = try JSONDecoder.api.decode(APIEnvelope.self, from: json)
        XCTAssertEqual(env.code, "WORKSPACE_NOT_READY")
    }

    func testDecodesWorkspaceDisplayNameFromSnakeCase() throws {
        let json = """
        {
          "ok": true,
          "workspaces": [
            {
              "id": "ws-internal-slug",
              "tenant_id": "tenant-abc",
              "workspace_name": "Acme Labs",
              "status": "active"
            }
          ]
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(MobileWorkspacesResponse.self, from: json)
        let ws = try XCTUnwrap(decoded.workspaces?.first)
        XCTAssertEqual(ws.workspaceName, "Acme Labs")
        XCTAssertEqual(ws.displayName, "Acme Labs")
    }

    func testWorkspaceDisplayNameFallsBackToId() {
        let ws = WorkspaceRecord(
            id: "ws-1",
            tenantId: "tenant-x",
            workspaceName: nil,
            status: "active",
            customDomainUrl: nil,
            cloudRunUrl: nil
        )
        XCTAssertEqual(ws.displayName, "ws-1")
    }

    func testDecodesOnboardingWorkstream() throws {
        let json = """
        {
          "ok": true,
          "workstream": {
            "status": "running",
            "artifact_url": "/api/fs/main/preview/onboarding/landing-page/",
            "steps": [
              { "id": "research_context", "title": "Research", "status": "running" }
            ]
          }
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(OnboardingWorkstreamResponse.self, from: json)
        XCTAssertTrue(decoded.workstream.isRunning)
        XCTAssertEqual(decoded.workstream.steps?.first?.id, "research_context")
    }

    func testDecodesMobileConnectorsResponse() throws {
        let json = """
        {
          "ok": true,
          "instanceId": "default",
          "connectors": [
            {
              "id": "slack",
              "title": "Slack",
              "authKind": "oauth",
              "oauthProvider": "slack",
              "actionCount": 3,
              "oauthCapable": true,
              "providerReady": true,
              "connected": false,
              "mobileConnectSupported": true,
              "setupKind": "oauth"
            }
          ]
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(MobileConnectorsResponse.self, from: json)
        XCTAssertEqual(decoded.connectors?.first?.id, "slack")
        XCTAssertEqual(decoded.connectors?.first?.mobileConnectSupported, true)
    }

    func testDecodesMobileConnectorTestResponse() throws {
        let json = """
        {
          "ok": true,
          "connectorId": "zendesk",
          "instanceId": "default",
          "connected": false,
          "message": "Missing required credentials (1).",
          "details": ["Missing SMARTAI_CONNECTOR_ZENDESK_API_TOKEN"],
          "missingRequired": ["SMARTAI_CONNECTOR_ZENDESK_API_TOKEN"],
          "checkedAt": "2026-06-23T00:00:00.000Z"
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(MobileConnectorTestResponse.self, from: json)
        XCTAssertEqual(decoded.connectorId, "zendesk")
        XCTAssertEqual(decoded.connected, false)
        XCTAssertEqual(decoded.missingRequired?.first, "SMARTAI_CONNECTOR_ZENDESK_API_TOKEN")
    }

    func testDecodesWorkspaceInfrastructureResponse() throws {
        let json = """
        {
          "ok": true,
          "infrastructure": {
            "version": 1,
            "headline": "Apps, email, browser, and public web.",
            "subheadline": "Built for agent teams.",
            "updatedAt": "2026-06-01T00:00:00.000Z",
            "capabilities": [
              {
                "id": "apps",
                "title": "Workspace Apps",
                "label": "Apps + SQL (paid)",
                "status": "ready",
                "summary": "Deploy API handlers.",
                "agentUse": "Agents deploy apps.",
                "endpoint": "/apps",
                "owner": "workspace",
                "updatedAt": null,
                "notes": null
              }
            ]
          }
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(WorkspaceInfrastructureResponse.self, from: json)
        XCTAssertEqual(decoded.infrastructure?.capabilities?.first?.id, "apps")
        XCTAssertEqual(decoded.infrastructure?.headline, "Apps, email, browser, and public web.")
    }
}
